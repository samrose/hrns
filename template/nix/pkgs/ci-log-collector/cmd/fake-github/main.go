// fake-github serves a small part of the GitHub REST API from files. The
// observability test uses it, so that the log collector can run without a
// GitHub token.
//
// Files below the directory:
//
//	<owner>/<repo>/runs.json              answer of GET /repos/<owner>/<repo>/actions/runs
//	<owner>/<repo>/jobs-<run>-<n>.json    answer of GET .../actions/runs/<run>/attempts/<n>/jobs
//	<owner>/<repo>/logs-<job>.txt         answer of GET .../actions/jobs/<job>/logs
//
// A job with no log file gets "410 Gone", the answer of GitHub for expired logs.
package main

import (
	"flag"
	"fmt"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
)

var (
	runsRe = regexp.MustCompile(`^/repos/([^/]+)/([^/]+)/actions/runs$`)
	jobsRe = regexp.MustCompile(`^/repos/([^/]+)/([^/]+)/actions/runs/(\d+)/attempts/(\d+)/jobs$`)
	logsRe = regexp.MustCompile(`^/repos/([^/]+)/([^/]+)/actions/jobs/(\d+)/logs$`)
)

func main() {
	dir := flag.String("dir", ".", "directory with the files")
	listen := flag.String("listen", "127.0.0.1:19500", "address to listen on")
	flag.Parse()

	serve := func(w http.ResponseWriter, path, contentType string) {
		data, err := os.ReadFile(path)
		if err != nil {
			http.Error(w, `{"message":"Gone"}`, http.StatusGone)
			return
		}
		w.Header().Set("Content-Type", contentType)
		w.Header().Set("X-RateLimit-Remaining", "4999")
		_, _ = w.Write(data)
	}

	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		log.Printf("%s %s", r.Method, r.URL.Path)
		if m := runsRe.FindStringSubmatch(r.URL.Path); m != nil {
			serve(w, filepath.Join(*dir, m[1], m[2], "runs.json"), "application/json")
		} else if m := jobsRe.FindStringSubmatch(r.URL.Path); m != nil {
			serve(w, filepath.Join(*dir, m[1], m[2], fmt.Sprintf("jobs-%s-%s.json", m[3], m[4])), "application/json")
		} else if m := logsRe.FindStringSubmatch(r.URL.Path); m != nil {
			serve(w, filepath.Join(*dir, m[1], m[2], fmt.Sprintf("logs-%s.txt", m[3])), "text/plain; charset=utf-8")
		} else {
			http.NotFound(w, r)
		}
	})
	log.Printf("fake GitHub API on http://%s, files from %s", *listen, *dir)
	log.Fatal(http.ListenAndServe(*listen, nil))
}
