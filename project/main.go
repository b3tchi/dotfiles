// project: the project registry (~/.config/project/projects.yaml) as one
// command for every shell (2026-12-10). It replaces the nushell module
// nushell/scripts/project (mod.nu, dropped with this): the same commands,
// messages and yaml, without a nushell start per call. The one thing a
// program cannot do - cd the shell it runs in - stays in nushell's
// config.nu: `project go` is a def there that cds into a local project and
// then runs `project go` here for the tmux part, and the startup line
// `cd (project here --path)`.
//
//	project list [--json]           the projects, with tmux's active groups
//	project lookup NAME             the entry as JSON, null when not registered
//	project names                   one name per line
//	project add NAME [PATH] [--ssh PROFILE]
//	project remove NAME
//	project config                  create the file if missing, run $EDITOR
//	project go NAME                 the project's tmux session: attach outside
//	                                tmux, switch the client inside it (created
//	                                if missing), tmux-to-workstation for a
//	                                remote one
//	project here [--path]           this shell's project: the tmux session
//	                                group, else the focused workspace
//	                                (wm-current-workspace); --path prints its
//	                                directory, for a local one that exists
//
// Exit 0, or 1 with the error on stderr. add/remove print the messages the
// nushell module printed. project/test-project.sh holds it to that module
// (dee4f830): the same answers, messages and written yaml. Built and
// installed by this directory's dot.yaml.
package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"

	"gopkg.in/yaml.v3"
)

type kind int

const (
	kNull kind = iota
	kBool
	kInt
	kFloat
	kStr
	kList
	kMap
)

type kv struct {
	k string
	v *val
}

// val is a nushell value as `open` makes one from yaml: key order kept.
type val struct {
	k kind
	b bool
	i int64
	f float64
	s string
	l []*val
	m []kv
}

func (v *val) get(key string) (*val, bool) {
	if v == nil || v.k != kMap {
		return nil, false
	}
	for _, e := range v.m {
		if e.k == key {
			return e.v, true
		}
	}
	return nil, false
}

func (v *val) without(key string) *val {
	o := &val{k: kMap}
	for _, e := range v.m {
		if e.k != key {
			o.m = append(o.m, e)
		}
	}
	return o
}

func configPath() string {
	return filepath.Join(os.Getenv("HOME"), ".config", "project", "projects.yaml")
}

// ---- yaml in --------------------------------------------------------------

func fromNode(n *yaml.Node) (*val, error) {
	switch n.Kind {
	case yaml.DocumentNode:
		if len(n.Content) == 0 {
			return &val{k: kNull}, nil
		}
		return fromNode(n.Content[0])
	case yaml.AliasNode:
		return fromNode(n.Alias)
	case yaml.SequenceNode:
		o := &val{k: kList}
		for _, c := range n.Content {
			x, err := fromNode(c)
			if err != nil {
				return nil, err
			}
			o.l = append(o.l, x)
		}
		return o, nil
	case yaml.MappingNode:
		o := &val{k: kMap}
		seen := map[string]bool{}
		for i := 0; i+1 < len(n.Content); i += 2 {
			key := n.Content[i].Value
			if seen[key] {
				return nil, fmt.Errorf("duplicate entry with key %q", key)
			}
			seen[key] = true
			x, err := fromNode(n.Content[i+1])
			if err != nil {
				return nil, err
			}
			o.m = append(o.m, kv{key, x})
		}
		return o, nil
	}
	return scalar(n), nil
}

func parseYAML(raw []byte) (*val, error) {
	var n yaml.Node
	if err := yaml.Unmarshal(raw, &n); err != nil {
		return nil, err
	}
	return fromNode(&n)
}

// scalar resolves a plain scalar as nushell's yaml reader does (YAML 1.2
// core: only true/false are booleans, `on`/`yes` stay strings).
func scalar(n *yaml.Node) *val {
	s := n.Value
	if n.Style&(yaml.DoubleQuotedStyle|yaml.SingleQuotedStyle|yaml.LiteralStyle|yaml.FoldedStyle) != 0 {
		return &val{k: kStr, s: s}
	}
	if n.Tag != "" && n.Tag != "!" && !strings.HasPrefix(n.Tag, "!!") {
		return &val{k: kStr, s: s}
	}
	switch n.ShortTag() {
	case "!!str", "!!timestamp", "!!binary":
		return &val{k: kStr, s: s}
	}
	switch s {
	case "", "~", "null", "Null", "NULL":
		return &val{k: kNull}
	case "true", "True", "TRUE":
		return &val{k: kBool, b: true}
	case "false", "False", "FALSE":
		return &val{k: kBool}
	}
	if i, ok := parseInt(s); ok {
		return &val{k: kInt, i: i}
	}
	if f, ok := parseFloat(s); ok {
		return &val{k: kFloat, f: f}
	}
	return &val{k: kStr, s: s}
}

func parseInt(s string) (int64, bool) {
	t := s
	neg := false
	if strings.HasPrefix(t, "-") || strings.HasPrefix(t, "+") {
		neg = t[0] == '-'
		t = t[1:]
	}
	base := 10
	switch {
	case strings.HasPrefix(t, "0x"):
		base, t = 16, t[2:]
	case strings.HasPrefix(t, "0o"):
		base, t = 8, t[2:]
	}
	if t == "" {
		return 0, false
	}
	u, err := strconv.ParseInt(t, base, 64)
	if err != nil {
		return 0, false
	}
	if neg {
		u = -u
	}
	return u, true
}

func parseFloat(s string) (float64, bool) {
	switch strings.ToLower(strings.TrimLeft(s, "+")) {
	case ".inf":
		return math.Inf(1), true
	case "-.inf":
		return math.Inf(-1), true
	case ".nan":
		return math.NaN(), true
	}
	if strings.ContainsAny(s, "xXoO_") || strings.Contains(strings.ToLower(s), "inf") || strings.Contains(strings.ToLower(s), "nan") {
		return 0, false
	}
	f, err := strconv.ParseFloat(s, 64)
	return f, err == nil
}

// ---- the registry (the nushell module's data / save_data) ------------------

func describe(v *val) string {
	switch v.k {
	case kNull:
		return "nothing"
	case kBool:
		return "bool"
	case kInt:
		return "int"
	case kFloat:
		return "float"
	case kStr:
		return "string"
	case kList:
		return "list<any>"
	}
	return "record"
}

// data reads the registry and normalises every entry (parse_project_entry):
// ssh null or "" is dropped, a non-string ssh is an error.
func data() (*val, error) {
	raw, err := os.ReadFile(configPath())
	if errors.Is(err, os.ErrNotExist) {
		return &val{k: kMap}, nil
	}
	if err != nil {
		return nil, err
	}
	root, err := parseYAML(raw)
	if err != nil {
		return nil, fmt.Errorf("%s: %v", configPath(), err)
	}
	if root.k == kNull {
		return &val{k: kMap}, nil
	}
	if root.k != kMap {
		return nil, fmt.Errorf("%s: not a record", configPath())
	}
	p, ok := root.get("projects")
	if !ok || p.k == kNull {
		return &val{k: kMap}, nil
	}
	if p.k != kMap {
		return nil, fmt.Errorf("%s: projects is not a record", configPath())
	}
	o := &val{k: kMap}
	for _, e := range p.m {
		if e.v.k != kMap {
			return nil, fmt.Errorf("project '%s': entry must be a record, got: %s", e.k, describe(e.v))
		}
		entry := e.v
		if ssh, ok := entry.get("ssh"); ok {
			switch {
			case ssh.k == kNull, ssh.k == kStr && ssh.s == "":
				entry = entry.without("ssh")
			case ssh.k != kStr:
				return nil, fmt.Errorf("project '%s': ssh field must be a string, got: %s", e.k, describe(ssh))
			}
		}
		o.m = append(o.m, kv{e.k, entry})
	}
	return o, nil
}

func saveData(projects *val) error {
	path := configPath()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	doc := &val{k: kMap, m: []kv{{"projects", projects}}}
	tmp := path + ".project.new"
	if err := os.WriteFile(tmp, toYAML(doc), 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// ---- JSON out -------------------------------------------------------------

func toJSON(b *bytes.Buffer, v *val) {
	switch v.k {
	case kNull:
		b.WriteString("null")
	case kBool:
		b.WriteString(strconv.FormatBool(v.b))
	case kInt:
		b.WriteString(strconv.FormatInt(v.i, 10))
	case kFloat:
		if math.IsInf(v.f, 0) || math.IsNaN(v.f) {
			b.WriteString("null")
			return
		}
		s := strconv.FormatFloat(v.f, 'f', -1, 64)
		if !strings.ContainsAny(s, ".eE") {
			s += ".0" // stays a float through `from json`
		}
		b.WriteString(s)
	case kStr:
		e := json.NewEncoder(b)
		e.SetEscapeHTML(false)
		e.Encode(v.s)
		b.Truncate(b.Len() - 1)
	case kList:
		b.WriteByte('[')
		for i, x := range v.l {
			if i > 0 {
				b.WriteByte(',')
			}
			toJSON(b, x)
		}
		b.WriteByte(']')
	case kMap:
		b.WriteByte('{')
		for i, e := range v.m {
			if i > 0 {
				b.WriteByte(',')
			}
			toJSON(b, &val{k: kStr, s: e.k})
			b.WriteByte(':')
			toJSON(b, e.v)
		}
		b.WriteByte('}')
	}
}

func printJSON(v *val) {
	var b bytes.Buffer
	toJSON(&b, v)
	b.WriteByte('\n')
	os.Stdout.Write(b.Bytes())
}

// ---- commands ---------------------------------------------------------------

func fail(err error) {
	fmt.Fprintf(os.Stderr, "%v\n", err)
	os.Exit(1)
}

func cmdLookup(name string) {
	p, err := data()
	if err != nil {
		fail(err)
	}
	if e, ok := p.get(name); ok {
		printJSON(e)
		return
	}
	printJSON(&val{k: kNull})
}

func cmdNames() {
	p, err := data()
	if err != nil {
		fail(err)
	}
	for _, e := range p.m {
		fmt.Println(e.k)
	}
}

// tmux's session groups, for list's `active`; none when tmux is not there
// or has no server.
func activeGroups() map[string]bool {
	g := map[string]bool{}
	if _, err := exec.LookPath("tmux"); err != nil {
		return g
	}
	out, err := exec.Command("tmux", "list-sessions", "-F", "#{session_group}").Output()
	if err != nil {
		return g
	}
	for _, l := range strings.Split(string(out), "\n") {
		if l != "" {
			g[l] = true
		}
	}
	return g
}

func cmdList(asJSON bool) {
	p, err := data()
	if err != nil {
		fail(err)
	}
	active := activeGroups()
	o := &val{k: kList}
	for _, e := range p.m {
		path, ok := e.v.get("path")
		if !ok {
			fail(fmt.Errorf("project '%s' has no path", e.k))
		}
		ssh, ok := e.v.get("ssh")
		if !ok {
			ssh = &val{k: kStr}
		}
		a := ""
		if active[e.k] {
			a = "*"
		}
		o.l = append(o.l, &val{k: kMap, m: []kv{
			{"name", &val{k: kStr, s: e.k}}, {"path", path}, {"ssh", ssh},
			{"active", &val{k: kStr, s: a}},
		}})
	}
	if asJSON {
		printJSON(o)
		return
	}
	if len(o.l) == 0 {
		fmt.Println("No projects registered")
		return
	}
	printTable(o)
}

// printTable: name, path, ssh, active, aligned; a value that is not a
// string printed as JSON.
func printTable(rows *val) {
	cols := []string{"name", "path", "ssh", "active"}
	cell := func(v *val) string {
		if v.k == kStr {
			return v.s
		}
		var b bytes.Buffer
		toJSON(&b, v)
		return b.String()
	}
	w := make([]int, len(cols))
	grid := [][]string{cols}
	for _, r := range rows.l {
		var line []string
		for _, c := range cols {
			v, _ := r.get(c)
			line = append(line, cell(v))
		}
		grid = append(grid, line)
	}
	for _, line := range grid {
		for i, c := range line {
			if n := len([]rune(c)); n > w[i] {
				w[i] = n
			}
		}
	}
	for _, line := range grid {
		var b strings.Builder
		for i, c := range line {
			if i == len(line)-1 {
				b.WriteString(c)
				break
			}
			b.WriteString(c)
			b.WriteString(strings.Repeat(" ", w[i]-len([]rune(c))+2))
		}
		fmt.Println(strings.TrimRight(b.String(), " "))
	}
}

// expand is nushell's `path expand`: ~ to $HOME, absolute against the
// working directory, symlinks resolved when the path exists, else only
// cleaned.
func expand(p string) string {
	if p == "~" || strings.HasPrefix(p, "~/") {
		p = filepath.Join(os.Getenv("HOME"), p[1:])
	}
	if !filepath.IsAbs(p) {
		wd, _ := os.Getwd()
		p = filepath.Join(wd, p)
	}
	if r, err := filepath.EvalSymlinks(p); err == nil {
		return r
	}
	return filepath.Clean(p)
}

func cmdAdd(args []string) {
	var pos []string
	ssh, sshSet := "", false
	for i := 0; i < len(args); i++ {
		switch a := args[i]; {
		case a == "--ssh" && i+1 < len(args):
			ssh, sshSet = args[i+1], true
			i++
		case strings.HasPrefix(a, "--ssh="):
			ssh, sshSet = a[len("--ssh="):], true
		default:
			pos = append(pos, a)
		}
	}
	if len(pos) < 1 || len(pos) > 2 {
		fail(errors.New("usage: project add NAME [PATH] [--ssh PROFILE]"))
	}
	name, path := pos[0], ""
	if len(pos) == 2 {
		path = pos[1]
	}
	if sshSet {
		if strings.TrimSpace(ssh) == "" {
			fail(errors.New("ssh profile name cannot be empty"))
		}
		if path == "" {
			fail(errors.New("path required when --ssh set"))
		}
	}
	// no PATH: the working directory as the shell names it ($PWD, as
	// nushell's $env.PWD - not expanded), PATH: `path expand`ed
	projectPath := ""
	if path != "" {
		projectPath = expand(path)
	} else {
		projectPath, _ = os.Getwd()
	}
	if _, err := os.Stat(projectPath); err != nil {
		fmt.Printf("Path does not exist: %s\n", projectPath)
		return
	}
	p, err := data()
	if err != nil {
		fail(err)
	}
	if _, ok := p.get(name); ok {
		fmt.Printf("Project '%s' already exists\n", name)
		return
	}
	entry := &val{k: kMap, m: []kv{{"path", &val{k: kStr, s: projectPath}}}}
	if sshSet {
		entry.m = append(entry.m, kv{"ssh", &val{k: kStr, s: ssh}})
	}
	p.m = append(p.m, kv{name, entry})
	if err := saveData(p); err != nil {
		fail(err)
	}
	if sshSet {
		fmt.Printf("Project '%s' registered at %s [ssh: %s]\n", name, projectPath, ssh)
	} else {
		fmt.Printf("Project '%s' registered at %s\n", name, projectPath)
	}
}

func cmdRemove(name string) {
	p, err := data()
	if err != nil {
		fail(err)
	}
	if _, ok := p.get(name); !ok {
		fmt.Printf("Project '%s' does not exist\n", name)
		return
	}
	if err := saveData(p.without(name)); err != nil {
		fail(err)
	}
	fmt.Printf("Project '%s' removed\n", name)
}

func cmdConfig() {
	path := configPath()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		fail(err)
	}
	if _, err := os.Stat(path); errors.Is(err, os.ErrNotExist) {
		if err := os.WriteFile(path, toYAML(&val{k: kMap, m: []kv{{"projects", &val{k: kMap}}}}), 0o644); err != nil {
			fail(err)
		}
	}
	ed := os.Getenv("EDITOR")
	if ed == "" {
		fail(errors.New("$EDITOR is not set"))
	}
	c := exec.Command(ed, path)
	c.Stdin, c.Stdout, c.Stderr = os.Stdin, os.Stdout, os.Stderr
	if err := c.Run(); err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) {
			os.Exit(ee.ExitCode())
		}
		fail(err)
	}
}

// here: the project this shell belongs to, as the nushell module's
// export-env worked it out - wm-current-workspace (the tmux session group,
// else the focused workspace), else $PROJECT when there is no wm-ipc.nu -
// and only a registered one.
// --path prints its directory instead, and only for a local entry whose
// directory exists: what the auto-cd cds into. Nothing printed is no project.
func cmdHere(path bool) {
	name := ""
	if out, err := exec.Command("wm-current-workspace").Output(); err == nil {
		name = strings.TrimSpace(string(out))
	}
	// $PROJECT (bashrc's) only where there is no wm-ipc.nu to ask, as the
	// module did; with one, a WM that does not answer is no project
	if name == "" || name == "local" {
		name = ""
		if _, err := os.Stat(filepath.Join(os.Getenv("HOME"), ".local", "bin", "wm-ipc.nu")); err != nil {
			name = os.Getenv("PROJECT")
		}
	}
	if name == "" {
		return
	}
	p, err := data()
	if err != nil {
		fail(err)
	}
	e, ok := p.get(name)
	if !ok {
		return
	}
	if !path {
		fmt.Println(name)
		return
	}
	if _, remote := e.get("ssh"); remote {
		return // remote is opt-in: never cd into it
	}
	d, ok := e.get("path")
	if !ok || d.k != kStr {
		return
	}
	if st, err := os.Stat(d.s); err == nil && st.IsDir() {
		fmt.Println(d.s)
	}
}

// run: a command on this terminal (tmux attaching takes it over), in dir;
// its exit code becomes ours.
func run(dir string, name string, args ...string) {
	c := exec.Command(name, args...)
	c.Dir = dir
	c.Stdin, c.Stdout, c.Stderr = os.Stdin, os.Stdout, os.Stderr
	if err := c.Run(); err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) {
			os.Exit(ee.ExitCode())
		}
		fail(err)
	}
}

// tmuxLines: `tmux list-sessions -F FORMAT`, one line each; none when there
// is no server.
func tmuxLines(format string) []string {
	out, err := exec.Command("tmux", "list-sessions", "-F", format).Output()
	if err != nil {
		return nil
	}
	var l []string
	for _, x := range strings.Split(string(out), "\n") {
		if x != "" {
			l = append(l, x)
		}
	}
	return l
}

// go: the module's `project go` without its cd (config.nu's def does that
// first): the messages and the remote / outside-tmux branches as they were.
// Inside tmux it now finds an existing session group - the module's
// `tmux list-sessions ... 2>/dev/null` handed tmux the redirect as
// arguments, so it never did and always started another session.
func cmdGo(name string) {
	p, err := data()
	if err != nil {
		fail(err)
	}
	e, ok := p.get(name)
	if !ok {
		fmt.Printf("Project '%s' does not exist\n", name)
		return
	}
	pv, ok := e.get("path")
	if !ok {
		fail(fmt.Errorf("invalid project entry: %s", name))
	}
	path := pv.s
	if pv.k != kStr {
		var b bytes.Buffer
		toJSON(&b, pv)
		path = b.String()
	}
	if ssh, remote := e.get("ssh"); remote {
		run("", "tmux-to-workstation", "connect", "-g", name, "--cwd", path, "--", ssh.s)
		return
	}
	if _, err := os.Stat(path); err != nil {
		fmt.Printf("Project path does not exist: %s\n", path)
		return
	}
	if os.Getenv("TMUX") == "" {
		run(path, "tmux-start", "attach", "0", name)
		return
	}
	for _, l := range tmuxLines("#{session_name} #{session_group}") {
		if i := strings.LastIndexByte(l, ' '); i > 0 && l[i+1:] == name {
			run("", "tmux", "switch-client", "-t", l[:i])
			return
		}
	}
	c := exec.Command("tmux-start", "start", "0", name)
	c.Dir = path
	c.Stderr = os.Stderr
	out, err := c.Output()
	if err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) {
			os.Exit(ee.ExitCode())
		}
		fail(err)
	}
	run("", "tmux", "switch-client", "-t", strings.TrimSpace(string(out)))
}

func main() {
	a := os.Args[1:]
	if len(a) == 0 {
		fail(errors.New("usage: project list [--json] | lookup NAME | names | add NAME [PATH] [--ssh PROFILE] | remove NAME | config | go NAME | here [--path]"))
	}
	switch {
	case a[0] == "lookup" && len(a) == 2:
		cmdLookup(a[1])
	case a[0] == "list" && len(a) == 1:
		cmdList(false)
	case a[0] == "list" && len(a) == 2 && a[1] == "--json":
		cmdList(true)
	case a[0] == "go" && len(a) == 2:
		cmdGo(a[1])
	case a[0] == "here" && len(a) == 1:
		cmdHere(false)
	case a[0] == "here" && len(a) == 2 && a[1] == "--path":
		cmdHere(true)
	case a[0] == "names" && len(a) == 1:
		cmdNames()
	case a[0] == "add":
		cmdAdd(a[1:])
	case a[0] == "remove" && len(a) == 2:
		cmdRemove(a[1])
	case a[0] == "config" && len(a) == 1:
		cmdConfig()
	default:
		fail(fmt.Errorf("project: unknown command or arguments: %s", strings.Join(a, " ")))
	}
}
