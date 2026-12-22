// Command wiki-oxide is the wiki-oxide MCP server: a Go port of server.py.
package main

import (
	"context"
	"fmt"
	"os"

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
	srv := mcp.NewServer(&mcp.Implementation{Name: "wiki-oxide"}, nil)
	(&tools.Server{Pool: lsp.NewPool()}).Register(srv)
	if err := srv.Run(context.Background(), &mcp.StdioTransport{}); err != nil {
		fmt.Fprintln(os.Stderr, "wiki-oxide:", err)
		os.Exit(1)
	}
}
