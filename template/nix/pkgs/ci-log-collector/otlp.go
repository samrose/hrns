package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"time"
)

// OTLP over HTTP with JSON encoding. The types hold only the fields that the
// collector sends. Reference: the OTLP specification, "OTLP/HTTP" and the
// JSON mapping of the protobuf messages (64-bit integers are strings, trace
// and span IDs are hex strings).

type anyValue struct {
	StringValue *string `json:"stringValue,omitempty"`
	IntValue    *string `json:"intValue,omitempty"`
}

type keyValue struct {
	Key   string   `json:"key"`
	Value anyValue `json:"value"`
}

func strAttr(k, v string) keyValue { return keyValue{Key: k, Value: anyValue{StringValue: &v}} }
func intAttr(k string, v int64) keyValue {
	s := strconv.FormatInt(v, 10)
	return keyValue{Key: k, Value: anyValue{IntValue: &s}}
}

type resource struct {
	Attributes []keyValue `json:"attributes"`
}

type scope struct {
	Name string `json:"name"`
}

type logRecord struct {
	TimeUnixNano         string     `json:"timeUnixNano"`
	ObservedTimeUnixNano string     `json:"observedTimeUnixNano"`
	SeverityNumber       int        `json:"severityNumber,omitempty"`
	SeverityText         string     `json:"severityText,omitempty"`
	Body                 anyValue   `json:"body"`
	Attributes           []keyValue `json:"attributes,omitempty"`
	TraceID              string     `json:"traceId,omitempty"`
	SpanID               string     `json:"spanId,omitempty"`
}

type scopeLogs struct {
	Scope      scope       `json:"scope"`
	LogRecords []logRecord `json:"logRecords"`
}

type resourceLogs struct {
	Resource  resource    `json:"resource"`
	ScopeLogs []scopeLogs `json:"scopeLogs"`
}

type logsRequest struct {
	ResourceLogs []resourceLogs `json:"resourceLogs"`
}

type numberDataPoint struct {
	Attributes        []keyValue `json:"attributes,omitempty"`
	StartTimeUnixNano string     `json:"startTimeUnixNano"`
	TimeUnixNano      string     `json:"timeUnixNano"`
	AsInt             string     `json:"asInt"`
}

type sum struct {
	DataPoints             []numberDataPoint `json:"dataPoints"`
	AggregationTemporality int               `json:"aggregationTemporality"` // 2: cumulative
	IsMonotonic            bool              `json:"isMonotonic"`
}

type metric struct {
	Name        string `json:"name"`
	Description string `json:"description,omitempty"`
	Unit        string `json:"unit,omitempty"`
	Sum         *sum   `json:"sum,omitempty"`
}

type scopeMetrics struct {
	Scope   scope    `json:"scope"`
	Metrics []metric `json:"metrics"`
}

type resourceMetrics struct {
	Resource     resource       `json:"resource"`
	ScopeMetrics []scopeMetrics `json:"scopeMetrics"`
}

type metricsRequest struct {
	ResourceMetrics []resourceMetrics `json:"resourceMetrics"`
}

const scopeName = "ci-log-collector"

func nanos(t time.Time) string { return strconv.FormatInt(t.UnixNano(), 10) }

type otlpSender struct {
	endpoint string // for example http://127.0.0.1:4318
	http     *http.Client
}

func newSender(endpoint string) *otlpSender {
	return &otlpSender{endpoint: endpoint, http: &http.Client{Timeout: 30 * time.Second}}
}

// post sends one request. It tries again on a network error or a 5xx/429
// response, because the Collector can be in a restart.
func (s *otlpSender) post(ctx context.Context, path string, payload any) error {
	data, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	var last error
	for attempt := 0; attempt < 5; attempt++ {
		if attempt > 0 {
			select {
			case <-ctx.Done():
				return ctx.Err()
			case <-time.After(time.Duration(attempt) * 2 * time.Second):
			}
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.endpoint+path, bytes.NewReader(data))
		if err != nil {
			return err
		}
		req.Header.Set("Content-Type", "application/json")
		resp, err := s.http.Do(req)
		if err != nil {
			last = err
			continue
		}
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 500))
		resp.Body.Close()
		if resp.StatusCode >= 200 && resp.StatusCode < 300 {
			return nil
		}
		last = fmt.Errorf("POST %s: HTTP %d: %s", path, resp.StatusCode, string(body))
		if resp.StatusCode != http.StatusTooManyRequests && resp.StatusCode < 500 {
			return last
		}
	}
	return last
}

func (s *otlpSender) sendLogs(ctx context.Context, res resource, records []logRecord) error {
	const batch = 1000
	for start := 0; start < len(records); start += batch {
		end := min(start+batch, len(records))
		req := logsRequest{ResourceLogs: []resourceLogs{{
			Resource:  res,
			ScopeLogs: []scopeLogs{{Scope: scope{Name: scopeName}, LogRecords: records[start:end]}},
		}}}
		if err := s.post(ctx, "/v1/logs", req); err != nil {
			return err
		}
	}
	return nil
}

func (s *otlpSender) sendMetrics(ctx context.Context, res resource, ms []metric) error {
	if len(ms) == 0 {
		return nil
	}
	return s.post(ctx, "/v1/metrics", metricsRequest{ResourceMetrics: []resourceMetrics{{
		Resource:     res,
		ScopeMetrics: []scopeMetrics{{Scope: scope{Name: scopeName}, Metrics: ms}},
	}}})
}
