// Package contract embeds the seed files that the server hands every new
// singer, so that a binary built from this module carries them. The rest of
// this folder is the contract itself; see README.md.
package contract

import "embed"

// Files holds seed/catalog.json and seed/library.json.
//
//go:embed seed/catalog.json seed/library.json
var Files embed.FS
