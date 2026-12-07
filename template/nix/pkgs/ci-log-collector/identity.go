package main

import "strings"

// Identity attributes.
//
// The traces of the GitHub receiver get the same `github.*` attributes in the
// Collector (see observability/otelcol.yaml, processor transform/identity).
// The names follow the `github` context of GitHub Actions (github.repository,
// github.workflow, github.job, github.sha, github.run_id, github.run_attempt).
//
// Loki makes index labels from only four of them (see observability/loki.yaml):
// github.repository, github.workflow, github.job, github.conclusion.
// All other attributes become structured metadata, which keeps the number of
// Loki streams small.
const serviceName = "github-actions"

// repoResource is the resource of repository-level metrics.
func repoResource(repo string) resource {
	return resource{Attributes: []keyValue{
		strAttr("service.name", serviceName),
		strAttr("github.repository", repo),
	}}
}

// jobResource is the resource of the log lines of one job. Every attribute
// here is the same for all lines of the job.
func jobResource(repo string, run ghRun, job ghJob) resource {
	return resource{Attributes: []keyValue{
		strAttr("service.name", serviceName),
		// Index labels.
		strAttr("github.repository", repo),
		strAttr("github.workflow", run.Name),
		strAttr("github.job", job.Name),
		strAttr("github.conclusion", run.Conclusion),
		// Structured metadata.
		intAttr("github.run_id", run.ID),
		intAttr("github.run_attempt", int64(run.RunAttempt)),
		strAttr("github.branch", run.HeadBranch),
		strAttr("github.sha", run.HeadSHA),
		strAttr("github.event", run.Event),
		strAttr("github.run_url", run.HTMLURL),
		intAttr("github.job_id", job.ID),
		strAttr("github.job_conclusion", job.Conclusion),
		strAttr("github.job_url", job.HTMLURL),
	}}
}

// lineAttributes are the attributes of one log line: the step that wrote it.
func lineAttributes(_ ghRun, _ ghJob, step *ghStep) []keyValue {
	if step == nil {
		return nil
	}
	return []keyValue{
		strAttr("github.step", step.Name),
		intAttr("github.step_number", int64(step.Number)),
		strAttr("github.step_conclusion", step.Conclusion),
	}
}

// lineSpanID is the span of the step that wrote the line, or the span of the job.
func lineSpanID(job ghJob, step *ghStep) string {
	if step == nil {
		return jobSpanID(job.ID)
	}
	return stepSpanID(job.ID, step.Name)
}

// errorAttributes are the attributes of the cicd.pipeline.run.errors counter,
// as the OpenTelemetry CI/CD conventions define them. error.type is the
// GitHub conclusion (failure, cancelled, timed_out, startup_failure).
func errorAttributes(workflow, errorType string) []keyValue {
	return []keyValue{
		strAttr("cicd.pipeline.name", workflow),
		strAttr("error.type", strings.ToLower(errorType)),
	}
}
