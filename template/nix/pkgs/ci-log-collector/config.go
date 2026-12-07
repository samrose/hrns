package main

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

const defaultAPIURL = "https://api.github.com"

// config comes from environment variables. The services definition sets them
// from nix/settings.nix and from .env.
type config struct {
	Token         string        // GITHUB_TOKEN
	WebhookSecret string        // GITHUB_WEBHOOK_SECRET
	Repositories  []string      // CILOGS_REPOSITORIES: "owner/name,owner/name"
	APIURL        string        // CILOGS_API_URL (tests use a local address)
	OTLPEndpoint  string        // CILOGS_OTLP_ENDPOINT
	StateDir      string        // CILOGS_STATE_DIR
	Conclusions   string        // CILOGS_CONCLUSIONS: "failed" or "all"
	MaxRunBytes   int64         // CILOGS_MAX_RUN_BYTES
	PollInterval  time.Duration // CILOGS_POLL_INTERVAL (0: no polling)
	Lookback      time.Duration // CILOGS_LOOKBACK
	Listen        string        // CILOGS_LISTEN
}

func env(name, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(name)); v != "" {
		return v
	}
	return fallback
}

func loadConfig() (config, error) {
	c := config{
		Token:         env("GITHUB_TOKEN", ""),
		WebhookSecret: env("GITHUB_WEBHOOK_SECRET", ""),
		APIURL:        strings.TrimRight(env("CILOGS_API_URL", defaultAPIURL), "/"),
		OTLPEndpoint:  strings.TrimRight(env("CILOGS_OTLP_ENDPOINT", "http://127.0.0.1:4318"), "/"),
		StateDir:      env("CILOGS_STATE_DIR", ".devstate/ci-log-collector"),
		Conclusions:   env("CILOGS_CONCLUSIONS", "failed"),
		Listen:        env("CILOGS_LISTEN", "127.0.0.1:9469"),
	}
	for _, r := range strings.Split(env("CILOGS_REPOSITORIES", ""), ",") {
		if r = strings.TrimSpace(r); r != "" {
			if strings.Count(r, "/") != 1 {
				return c, fmt.Errorf("CILOGS_REPOSITORIES: %q is not in the form owner/name", r)
			}
			c.Repositories = append(c.Repositories, r)
		}
	}
	if c.Conclusions != "failed" && c.Conclusions != "all" {
		return c, fmt.Errorf("CILOGS_CONCLUSIONS must be \"failed\" or \"all\", not %q", c.Conclusions)
	}
	var err error
	if c.MaxRunBytes, err = strconv.ParseInt(env("CILOGS_MAX_RUN_BYTES", "20000000"), 10, 64); err != nil || c.MaxRunBytes <= 0 {
		return c, fmt.Errorf("CILOGS_MAX_RUN_BYTES must be a positive number of bytes")
	}
	if c.PollInterval, err = time.ParseDuration(env("CILOGS_POLL_INTERVAL", "60s")); err != nil || c.PollInterval < 0 {
		return c, fmt.Errorf("CILOGS_POLL_INTERVAL must be a duration such as 60s")
	}
	if c.Lookback, err = time.ParseDuration(env("CILOGS_LOOKBACK", "24h")); err != nil || c.Lookback <= 0 {
		return c, fmt.Errorf("CILOGS_LOOKBACK must be a duration such as 24h")
	}
	return c, nil
}
