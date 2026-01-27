package main

import (
    "embed"
    "io/fs"
    "net/http"
)

// Embed the contents of the "assets" directory.
//go:embed assets/**
var embeddedFiles embed.FS

// Expose the embedded files as an http.FileSystem.
var assets http.FileSystem

func init() {
    subFS, err := fs.Sub(embeddedFiles, "assets")
    if err != nil {
        panic(err)
    }
    assets = http.FS(subFS)
}
