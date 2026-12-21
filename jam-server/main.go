// Command jam lets guests control the music on one Fakeflix user's iPhone from a web page.
//
// It sits beside a Jellyfin server, behind the same address. The app holds a WebSocket open to it while a Jam runs;
// guests open a secret link, browse the music library through a short list of read and edit actions, and have their
// playback taps passed to the app. No audio goes through it, and nothing is written to disk.
package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
)

func env(name, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(name)); v != "" {
		return v
	}
	return fallback
}

func main() {
	log.SetFlags(0)
	server := newServer(strings.TrimRight(env("JAM_JELLYFIN", "http://127.0.0.1:8096"), "/"))
	listener := &http.Server{
		Addr:              env("JAM_LISTEN", "127.0.0.1:8098"),
		Handler:           server.routes(),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       2 * time.Minute,
		MaxHeaderBytes:    32 << 10,
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go server.sweep(ctx)
	go func() {
		<-ctx.Done()
		quick, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		_ = listener.Shutdown(quick)
	}()
	log.Printf("jam: listening on %s", listener.Addr)
	if err := listener.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatalf("jam: %v", err)
	}
}
