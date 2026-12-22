package tags

import (
	"encoding/json"
	"os"
	"reflect"
	"testing"
)

func TestFrontmatterEnd(t *testing.T) {
	tests := []struct {
		name  string
		lines []string
		want  int
	}{
		{"empty", nil, -1},
		{"no fence", []string{"tags: [a]", "---"}, -1},
		{"dash close", []string{"---", "a: 1", "---"}, 2},
		{"dots close", []string{"---", "a: 1", "..."}, 2},
		{"unclosed", []string{"---", "a: 1", "body"}, -1},
		{"immediate close", []string{"---", "---"}, 1},
		{"padded fences", []string{" --- ", "a", "\t---\t"}, 2},
		{"first close wins", []string{"---", "a", "...", "---"}, 2},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			if got := FrontmatterEnd(tc.lines); got != tc.want {
				t.Fatalf("got %d want %d", got, tc.want)
			}
		})
	}
}

func TestIsHexColour(t *testing.T) {
	tests := map[string]bool{
		"#000": true, "#CB4B16": true, "#11223344": true, "#1234": true,
		"#cafe": false, "#cafe1": false, "#cafe12": true, "#12345": false, "#12": false,
		"#abcdef": false, "#abcdeg1": false, "000": false, "": false, "#": false,
		"#1234567": false, "#123456789": false, "#ABCDEF1": false, "#ABCDE1": true,
	}
	for in, want := range tests {
		if got := IsHexColour(in); got != want {
			t.Errorf("IsHexColour(%q)=%v want %v", in, got, want)
		}
	}
}

// TestNoteTagsPythonTable replays testdata/python_cases.json, generated from
// python's own _note_frontmatter_tags by testdata/gen_cases.py. It guards the
// PyYAML (YAML 1.1) vs yaml.v3 (YAML 1.2) drift. A "crash" entry means python
// raised a non-YAMLError (e.g. ValueError on 2024-13-45); Go returns no tags.
func TestNoteTagsPythonTable(t *testing.T) {
	raw, err := os.ReadFile("testdata/python_cases.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases []struct {
		Name  string   `json:"name"`
		Text  string   `json:"text"`
		Tags  []string `json:"tags"`
		Crash string   `json:"crash"`
	}
	if err := json.Unmarshal(raw, &cases); err != nil {
		t.Fatal(err)
	}
	if len(cases) < 50 {
		t.Fatalf("table too small: %d", len(cases))
	}
	for _, c := range cases {
		t.Run(c.Name, func(t *testing.T) {
			got := NoteTags(c.Text)
			want := c.Tags
			if len(got) == 0 && len(want) == 0 {
				return
			}
			if !reflect.DeepEqual(got, want) {
				t.Fatalf("text %q\n got  %q\n want %q", c.Text, got, want)
			}
		})
	}
}
