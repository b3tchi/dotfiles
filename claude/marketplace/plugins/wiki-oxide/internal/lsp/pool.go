package lsp

import (
	"errors"
	"path/filepath"
	"sync"
	"time"
)

// Pool maps a resolved vault path to its live Client. Lazy spawn, self-heal
// when the process has exited.
type Pool struct {
	mu      sync.Mutex
	clients map[string]*Client
	start   func(cwd string) (*Client, error)
}

// NewPool returns a pool that spawns markdown-oxide.
func NewPool() *Pool {
	return NewPoolWith(func(cwd string) (*Client, error) { return Start(cwd, nil) })
}

// NewPoolWith returns a pool using a custom spawner (tests).
func NewPoolWith(start func(cwd string) (*Client, error)) *Pool {
	return &Pool{clients: map[string]*Client{}, start: start}
}

func resolve(vault string) string {
	if abs, err := filepath.Abs(vault); err == nil {
		vault = abs
	}
	if r, err := filepath.EvalSymlinks(vault); err == nil {
		return r
	}
	return filepath.Clean(vault)
}

// Get returns the live client for vault, replacing one whose process exited.
func (p *Pool) Get(vault string) (*Client, error) {
	key := resolve(vault)
	p.mu.Lock()
	defer p.mu.Unlock()
	if c := p.clients[key]; c != nil {
		if c.Alive() {
			return c, nil
		}
		delete(p.clients, key)
	}
	c, err := p.start(key)
	if err != nil {
		return nil, err
	}
	p.clients[key] = c
	return c, nil
}

// Evict kills and drops the client for vault. Safe if absent.
func (p *Pool) Evict(vault string) {
	key := resolve(vault)
	p.mu.Lock()
	c := p.clients[key]
	delete(p.clients, key)
	p.mu.Unlock()
	if c != nil {
		c.Kill()
	}
}

// Close kills every pooled client and waits (up to 3 s each) for its
// reader to see the child exit, so the server does not leave markdown-oxide
// behind (dotfiles-uxvk). Safe to call more than once; the pool stays
// usable and spawns fresh clients afterwards.
func (p *Pool) Close() {
	p.mu.Lock()
	clients := p.clients
	p.clients = map[string]*Client{}
	p.mu.Unlock()
	for _, c := range clients {
		c.Kill()
	}
	for _, c := range clients {
		select {
		case <-c.closed:
		case <-time.After(3 * time.Second):
		}
	}
}

// WithRetry runs fn on the vault's client. On a stale error or timeout it
// evicts the client and retries once with a fresh one, then returns the
// last error. Other errors return at once.
func WithRetry[T any](p *Pool, vault string, fn func(*Client) (T, error)) (T, error) {
	var zero T
	var last error
	for attempt := 0; attempt < 2; attempt++ {
		c, err := p.Get(vault)
		if err != nil {
			return zero, err
		}
		v, err := fn(c)
		if err == nil {
			return v, nil
		}
		if !IsStale(err) && !errors.Is(err, ErrTimeout) {
			return zero, err
		}
		last = err
		p.Evict(vault)
	}
	return zero, last
}
