package contract

import (
	"bytes"
	"encoding/json"
	"os"
	"testing"
)

func TestDiscoverFixture(t *testing.T) {
	raw, err := os.ReadFile("../../../contract/fixtures/discover/list.json")
	if err != nil {
		t.Fatal(err)
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	var r DiscoverResponse
	if err := dec.Decode(&r); err != nil {
		t.Fatal(err)
	}
	if len(r.Packs) != 2 || *r.Packs[0].OwnerName != "Bea" || r.Packs[1].OwnerName != nil || r.Packs[0].Exercises[0].Media == nil {
		t.Errorf("%+v", r)
	}
}
