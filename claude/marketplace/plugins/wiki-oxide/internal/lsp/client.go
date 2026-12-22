// Package lsp is a thin LSP client over markdown-oxide's stdio, plus a pool
// of one client per vault. Port of LspClient/LspPool in server.py; every
// markdown-oxide workaround documented there is kept.
package lsp

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

var (
	// ErrTimeout: a request got no response within its timeout.
	ErrTimeout = errors.New("lsp: request timed out")
	// ErrClosed: the child process is gone (stdout EOF or killed).
	ErrClosed = errors.New("lsp: server process closed")
)

const (
	requestTimeout = 8 * time.Second
	initTimeout    = 10 * time.Second
)

// nudgeSleep gives markdown-oxide time to re-index after a Changed burst.
var nudgeSleep = 500 * time.Millisecond

// IsStale reports whether err means the child is dead or its pipe is broken
// (EPIPE, ECONNRESET, closed pipe, reader EOF). Timeouts are not stale.
func IsStale(err error) bool {
	return errors.Is(err, ErrClosed) ||
		errors.Is(err, syscall.EPIPE) ||
		errors.Is(err, syscall.ECONNRESET) ||
		errors.Is(err, os.ErrClosed) ||
		errors.Is(err, io.ErrClosedPipe)
}

type response struct {
	Result json.RawMessage
	Err    *struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
}

// Client talks to one markdown-oxide process.
type Client struct {
	cwd string
	cmd *exec.Cmd

	wmu   sync.Mutex // serialises writes
	stdin io.WriteCloser

	mu      sync.Mutex // guards nextID, pending
	nextID  int64
	pending map[int64]chan response

	closed  chan struct{} // closed when the reader sees EOF
	timeout time.Duration
}

// DefaultCommand is the language server launched in the vault.
var DefaultCommand = []string{"markdown-oxide"}

// Start launches argv in cwd (stderr discarded) and runs the LSP handshake.
func Start(cwd string, argv []string) (*Client, error) {
	if len(argv) == 0 {
		argv = DefaultCommand
	}
	cmd := exec.Command(argv[0], argv[1:]...)
	cmd.Dir = cwd
	cmd.Stderr = nil // os.DevNull
	setDeathSignal(cmd)
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	c := &Client{
		cwd:     cwd,
		cmd:     cmd,
		stdin:   stdin,
		nextID:  1,
		pending: map[int64]chan response{},
		closed:  make(chan struct{}),
		timeout: requestTimeout,
	}
	go c.reader(stdout)
	if err := c.initialize(); err != nil {
		c.Kill()
		return nil, err
	}
	return c, nil
}

// Alive reports whether the child's stdout is still open.
func (c *Client) Alive() bool {
	select {
	case <-c.closed:
		return false
	default:
		return true
	}
}

// Kill terminates the child. Safe to call more than once.
func (c *Client) Kill() {
	if c.cmd != nil && c.cmd.Process != nil {
		_ = c.cmd.Process.Kill()
	}
}

// reader is the only reader of the child's stdout.
func (c *Client) reader(r io.Reader) {
	br := bufio.NewReader(r)
	defer func() {
		close(c.closed)
		c.mu.Lock()
		// fail every waiter: closing makes <-ch yield a zero response, and
		// request() checks c.closed to tell that from a real reply.
		for id, ch := range c.pending {
			close(ch)
			delete(c.pending, id)
		}
		c.mu.Unlock()
		_ = c.cmd.Wait()
	}()
	for {
		length := 0
		for {
			line, err := br.ReadString('\n')
			if err != nil {
				return
			}
			line = strings.TrimRight(line, "\r\n")
			if line == "" {
				break
			}
			key, val, _ := strings.Cut(line, ":")
			if strings.EqualFold(strings.TrimSpace(key), "content-length") {
				length, _ = strconv.Atoi(strings.TrimSpace(val))
			}
		}
		body := make([]byte, length)
		if _, err := io.ReadFull(br, body); err != nil {
			return
		}
		var msg struct {
			ID     json.RawMessage `json:"id"`
			Method string          `json:"method"`
			Params struct {
				Items []json.RawMessage `json:"items"`
			} `json:"params"`
			Result json.RawMessage `json:"result"`
			Error  *struct {
				Code    int    `json:"code"`
				Message string `json:"message"`
			} `json:"error"`
		}
		if json.Unmarshal(body, &msg) != nil {
			continue // malformed body skipped
		}
		hasID := len(msg.ID) > 0 && string(msg.ID) != "null"
		switch msg.Method {
		case "client/registerCapability", "client/unregisterCapability":
			if hasID { // auto-ack so the server does not stall
				c.sendReply(msg.ID, json.RawMessage("null"))
			}
			continue
		case "workspace/configuration":
			if hasID {
				nulls := make([]any, len(msg.Params.Items))
				b, _ := json.Marshal(nulls)
				c.sendReply(msg.ID, b)
			}
			continue
		}
		if msg.Method != "" || !hasID {
			continue // server-initiated request/notification: ignored
		}
		id, err := strconv.ParseInt(string(msg.ID), 10, 64)
		if err != nil {
			continue
		}
		c.mu.Lock()
		ch, ok := c.pending[id]
		delete(c.pending, id)
		c.mu.Unlock()
		if ok { // late responses (request already timed out) are dropped
			ch <- response{Result: msg.Result, Err: msg.Error}
			close(ch)
		}
	}
}

func (c *Client) sendReply(id json.RawMessage, result json.RawMessage) {
	_ = c.send(map[string]any{"jsonrpc": "2.0", "id": id, "result": result})
}

func (c *Client) send(msg any) error {
	body, err := json.Marshal(msg)
	if err != nil {
		return err
	}
	if !c.Alive() {
		return ErrClosed
	}
	c.wmu.Lock()
	defer c.wmu.Unlock()
	frame := append([]byte(fmt.Sprintf("Content-Length: %d\r\n\r\n", len(body))), body...)
	_, err = c.stdin.Write(frame)
	return err
}

func (c *Client) request(method string, params any, timeout time.Duration) (response, error) {
	ch := make(chan response, 1)
	c.mu.Lock()
	id := c.nextID
	c.nextID++
	c.pending[id] = ch
	c.mu.Unlock()
	forget := func() {
		c.mu.Lock()
		delete(c.pending, id)
		c.mu.Unlock()
	}
	if err := c.send(map[string]any{"jsonrpc": "2.0", "id": id, "method": method, "params": params}); err != nil {
		forget()
		return response{}, err
	}
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	select {
	case resp, ok := <-ch:
		if !ok {
			return response{}, ErrClosed
		}
		return resp, nil
	case <-timer.C:
		forget()
		return response{}, fmt.Errorf("%w: %s after %s", ErrTimeout, method, timeout)
	}
}

func (c *Client) notify(method string, params any) error {
	return c.send(map[string]any{"jsonrpc": "2.0", "method": method, "params": params})
}

func fileURI(p string) string { return "file://" + p }

func (c *Client) initialize() error {
	uri := fileURI(c.cwd)
	if _, err := c.request("initialize", map[string]any{
		"processId":        nil,
		"rootUri":          uri,
		"workspaceFolders": []map[string]any{{"uri": uri, "name": filepath.Base(c.cwd)}},
		"capabilities":     map[string]any{},
	}, initTimeout); err != nil {
		return err
	}
	return c.notify("initialized", map[string]any{})
}

// results decodes a response's result as a list; null or error → empty,
// as python's `resp.get("result") or []`.
func results(resp response, err error) ([]map[string]any, error) {
	if err != nil {
		return nil, err
	}
	out := []map[string]any{}
	if len(resp.Result) > 0 && string(resp.Result) != "null" {
		if json.Unmarshal(resp.Result, &out) != nil {
			return []map[string]any{}, nil
		}
	}
	return out, nil
}

// WorkspaceSymbol runs workspace/symbol.
func (c *Client) WorkspaceSymbol(query string) ([]map[string]any, error) {
	return results(c.request("workspace/symbol", map[string]any{"query": query}, c.timeout))
}

// References returns backlinks to the note at uri. It sends didOpen with the
// file's text (so the server's document store matches disk) and never
// didClose: didClose wedges later references calls on the same URI.
// Position is line 1 char 0, the first body line; the heading line returns
// nothing because markdown-oxide does not resolve it as a wikilink target.
func (c *Client) References(uri, path string) ([]map[string]any, error) {
	text, _ := os.ReadFile(path) // unreadable → empty text, as python
	if err := c.notify("textDocument/didOpen", map[string]any{
		"textDocument": map[string]any{
			"uri": uri, "languageId": "markdown", "version": 1,
			"text": string(text),
		},
	}); err != nil {
		return nil, err
	}
	return results(c.request("textDocument/references", map[string]any{
		"textDocument": map[string]any{"uri": uri},
		"position":     map[string]any{"line": 1, "character": 0},
		"context":      map[string]any{"includeDeclaration": false},
	}, c.timeout))
}

// Nudge makes the server re-scan: one Changed event per .md under vault,
// then a short sleep so it can re-index. Nothing is sent for an empty vault.
func (c *Client) Nudge(vault string) error {
	changes := []map[string]any{}
	_ = filepath.WalkDir(vault, func(p string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() && strings.HasSuffix(p, ".md") {
			changes = append(changes, map[string]any{"uri": fileURI(p), "type": 2})
		}
		return nil
	})
	if len(changes) == 0 {
		return nil
	}
	if err := c.notify("workspace/didChangeWatchedFiles", map[string]any{"changes": changes}); err != nil {
		return err
	}
	time.Sleep(nudgeSleep)
	return nil
}
