//go:build relink_desktop && !ios

package main

import (
	"encoding/json"
	"errors"
	"os"
	"testing"
)

// Flutter generates the inputs with the production subscription parser and
// both Mac routing modes. Stop at the device boundary, before changing routes.
func TestMacProfiles(t *testing.T) {
	path := os.Getenv("RELINK_TEST_PROFILES")
	if path == "" {
		t.Skip("set RELINK_TEST_PROFILES to the output of apple_profiles_test.dart")
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var cases []struct{ ID, Config, Naive string }
	if err = json.Unmarshal(raw, &cases); err != nil || len(cases) != 28 {
		t.Fatalf("expected 28 configurations: %v", err)
	}
	for _, p := range cases {
		t.Run(p.ID, func(t *testing.T) {
			code := startEngine(p.Config, p.Naive, t.TempDir(), func() (int, error) { return -1, errors.New("intentional stop before TUN") })
			if code != 4 || listener != nil || transport != nil {
				t.Fatalf("unexpected startup stage or leaked runtime at stage %d", code)
			}
		})
	}
}
