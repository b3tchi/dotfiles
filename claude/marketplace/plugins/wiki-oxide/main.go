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
	// Startup check as python's __main__: legacy detection from the launch cwd.
	if _, err := vault.Detect(""); err != nil {
		fmt.Fprint(os.Stderr, "wiki-oxide: no vault detected.\n"+
			"Run from a directory containing a vault marker (.moxide.toml or .obsidian),\n"+
			"or set the WIKI_ROOT environment variable to an existing vault path.\n")
		os.Exit(1)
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
