# Product

Central hub for this PKM. Every typed zettel is reachable from here.

## Stories

### [[pn001|developer]]

- [[us001|mark project as remote so terminals open against the remote host]] >> [[im002]]
- [[us002|register a location as a project and navigate to it easily]] >> [[im001]]
- [[us003|create diagrams]] >> [[im003]]
- [[us004|xrdp access hardened with TLS before exposing it beyond localhost]] (dropped → [[us008]])
- [[us005|the shared i3 config verified live on native linux and proot]]
- [[us006|visualize-note-relations]] >> [[im004]]
- [[us007|work remotely on my development machine — full desktop from another device]] >> [[im005]]
- [[us008|securely access and work on my workstation remotely with full desktop]]
- [[us009|selecting a graph node or diagram element in the preview opens its source in the editor]] (draft)
- [[us010|running akm-graph preview highlights the zettel under the editor cursor without reloading]] >> [[im004]]
- [[us011|clipboard history captures images and shows thumbnails in the picker]] (draft)
- [[us012|clip glue rewritten in nushell per the adr0002 boundary]] (draft)
- [[us013|delete the copyq and clipcat rollback trees after one cycle of daily use]] (draft)
- [[us014|fresh installs pull the clipboard-history backend via meta-packages]] (draft)
- [[us015|picker-overlay-visual-parity]] (done) >> [[im006]]
- [[us017|recall-clipboard-history]] (draft)
- [[us018|clip-picker-esc-instant-close-rdp]] (draft)
- [[us019|programmable-global-keybinds]] (done) >> [[im010]]
- [[us020|per-display-bind-expression]]
- [[us022|agent-counts-per-project]] (done) >> [[im011]]
- [[us023|agent-counts-where-i-already-look]] (draft)
- [[us027|ultrawide-focus-actuator]] (done) >> [[poc028]]
- [[us028|ultrawide-lens-focus-control]] (ready) >> [[im014]]
- [[us029|s5kjn1-auto-exposure-tuning]] (draft)
- [[us030|camera-keyboard-focus-exposure]] (done) >> [[im015]]
- [[us031|photo-gallery]] (ready)

## Features

- [[ft001|project registry and navigation module]]
- [[ft002|d2-preview-router]]
- [[ft003|i3-config-layering]]
- [[ft004|akm-graph]]
- [[ft005|file-preview-daemon]]
- [[ft006|region-capture]]
- [[ft007|shared-clipboard-history]]
- [[ft008|shared-combobox-dialog-control]]
- [[ft009|mode-bar-control]]
- [[ft010|notification-service]] >> [[im008]]
- [[ft011|global-hotkey-layer]]
- [[ft012|agent-census]] >> [[im011]]
- [[ft013|infinifu-runtime-neutral-lifecycle]]
- [[ft014|pi-visible-tmux-worker-orchestration]]

## Architecture Decision Records

### [[cat001|workflow-tooling]]

- [[adr0001|Nushell as primary language for scripts and data manipulation]]
- [[adr0002|When to use bash (vs nushell)]]
- [[adr0003|When to use a compiled helper (Go) instead of nushell]]
- [[adr0007|preview reverse channel routes server-side daemon-to-daemon, not via browser postMessage relay]]
- [[adr0010|the clipboard picker publishes to the clipboard, it never synthesizes a paste]]
- [[adr0011|bespoke clipnotify file store over vendor clipboard managers]]
- [[adr0015|Python is an allowed language for X-ecosystem clients and prototypes]]
- [[adr0026|AKM lineage is declared by section, never inferred from a prose mention]]
- [[adr0027|A delegated stage's completion is read from a typed field, never from its prose]]
- [[adr0025|census reads supported surface only]]
- [[adr0028|tmux hosts and displays agent workers; it never carries their messages]]
- [[adr0029|agent-census --fast reads accounts' internal state files, opt-in and parity-guarded]]
- [[adr0030|Go for agent-monitor, an interactive terminal UI]]
- [[adr0031|a consumer may format what it displays; the log's subject column stays underived]]
- [[adr0032|the bus carries two envelope kinds, and kind names the shape of content]]
- [[adr0033|while alpha, bus breaking changes are hard cutovers with a protocol bump for diagnosis]]
- [[adr0034|every bus party is addressed by a minted, never-reused address; names are labels for display]]
- [[adr0043|tmux send-keys ban binds agent workers only; the user-owned cmdline session is carved out]]
- [[adr0044|cmdline tmux carve-out covers its job windows and self-pane introspection]]
- [[adr0045|cmdline tmux carve-out covers paste-buffer replies and reading the pane's pid and tty]]

### [[cat002|display-platform]]

- [[adr0004|xrdp + xorgxrdp + llvmpipe as the WSL2 full-desktop remoting stack]]
- [[adr0005|No d3d12 GPU acceleration outside the WSLg-blessed path on WSL2]]
- [[adr0006|preview-d embeds peer daemons via same-origin proxy or cross-origin iframe by frame-header]]
- [[adr0009|preview-d embeds every peer daemon as a direct cross-origin iframe]]
- [[adr0012|notification server is a user-bus singleton daemon, bars are read-only consumers]]
- [[adr0013|persistent age-capped notification store]]
- [[adr0046|notification history since last boot, max 7 days]]
- [[adr0014|reader loops fail fast and are rate-bounded when their runtime dir vanishes]]
- [[adr0037|quickshell bar layout is per-machine data, a JSON file rotz links by hostname]]
- [[adr0038|screen corners and cutouts are machine data from gmobile; the bars cover them, tiles stay rectangular]]
- [[adr0041|A hotkeyd overlay layer's terminal keys exit, its step keys stay, and it has no OnExit]]
- [[adr0042|An overlay that outlives its hotkeyd layer owns kwi3's mode until it closes]]

## AKM Reference

- [[akm]] — knowledge model: every zettel type, its schema and life-cycle
