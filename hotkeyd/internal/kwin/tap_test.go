package kwin

import "testing"

func TestDecodeTap(t *testing.T) {
	ev, _, err := decodeLine([]byte(`{"mods":0,"tap":64,"ms":120}`))
	if want := (Event{Kind: "mods", Tap: ModSuper, TapMS: 120}); err != nil || ev != want {
		t.Fatalf("got %+v, %v; want %+v", ev, err, want)
	}
	ev, _, err = decodeLine([]byte(`{"mods":0}`)) // a plugin without taps
	if want := (Event{Kind: "mods"}); err != nil || ev != want {
		t.Fatalf("got %+v, %v; want %+v", ev, err, want)
	}
}
