// Command wiki-oxide is the wiki-oxide MCP server: a Go port of server.py.
package main

import (
	"context"
	"fmt"
	"os"
	"os/signal"
	"syscall"

	"github.com/modelcontextprotocol/go-sdk/mcp"

	"wiki-oxide/internal/lsp"
	"wiki-oxide/internal/tools"
	"wiki-oxide/internal/vault"
)

func main() {
	// No vault at the launch directory is not fatal: every tool resolves its
	// vault per call from its cwd argument. The python server exited 1 here,
	// which left Claude sessions started outside a vault without the server
	// (dotfiles-drt6); a note on stderr (Claude Code's MCP log) remains.
	if _, err := vault.Detect(""); err != nil {
		fmt.Fprintln(os.Stderr, "wiki-oxide: no vault at the launch directory; tools need a cwd inside one (.moxide.toml or .obsidian marker, or WIKI_ROOT).")
	}
	// SIGTERM, SIGINT and SIGHUP end Run like stdin EOF does, so the pool's
	// markdown-oxide children are stopped on every exit we get to see; a
	// SIGKILL is covered by their parent-death signal (dotfiles-uxvk).
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT, syscall.SIGHUP)
	pool := lsp.NewPool()
	srv := mcp.NewServer(&mcp.Implementation{Name: "wiki-oxide"}, nil)
	(&tools.Server{Pool: pool}).Register(srv)
	err := srv.Run(ctx, &mcp.StdioTransport{})
	stop()
	pool.Close()
	if err != nil && ctx.Err() == nil {
		fmt.Fprintln(os.Stderr, "wiki-oxide:", err)
		os.Exit(1)
	}
}
