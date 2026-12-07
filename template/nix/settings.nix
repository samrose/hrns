# The one place for ports, the state directory, and data volume settings.
# Change a value here, then enter the shell again and run `stack down` and `stack up`.
{
  # All service state goes below this directory in the project. It is git-ignored.
  stateDir = ".devstate";

  # Every service listens on 127.0.0.1 only.
  ports = {
    kandev = 38429; # task board page and API
    kandevAgentctl = 39429; # Kandev's helper process for agents
    structurizr = 8200; # architecture diagrams
    structurizrMcp = 8201; # Structurizr MCP server (HTTP)
    grafana = 3000; # dashboards
    prometheus = 9090; # metric store
    loki = 3100; # log store
    lokiGrpc = 9096; # Loki internal
    tempo = 3200; # trace store
    tempoGrpc = 9095; # Tempo internal
    tempoOtlp = 4327; # Tempo receives traces from the Collector here
    otlpGrpc = 4317; # Collector receives OTLP (gRPC)
    otlpHttp = 4318; # Collector receives OTLP (HTTP)
    webhook = 19418; # Collector receives GitHub webhooks here (path /events)
    collectorHealth = 13133; # Collector health check
    collectorMetrics = 8888; # Collector's own metrics
    logCollector = 9469; # CI log collector: its metrics, and its webhook (path /webhook)
    processCompose = 8299; # process-compose control API
  };

  github = {
    # Repositories to watch, as "owner/name". An empty list means: the
    # repository of the `origin` remote of this checkout.
    repositories = [ ];
    # Interval of the version-control metric scrape (GitHub API).
    scrapeInterval = "300s";
  };

  # CI log collection. Job logs can be large and can contain secrets.
  logs = {
    # "failed": collect logs only for failed, cancelled and timed-out runs.
    # "all":    collect logs for all completed runs.
    conclusions = "failed";
    # Loki deletes log lines that are older than this.
    retention = "168h";
    # The maximum log size for one run, in bytes. The remainder is dropped.
    maxRunBytes = 20000000;
    # Interval between two polls of the GitHub API.
    pollInterval = "60s";
    # On the first start, collect runs that completed in this period.
    lookback = "24h";
  };

  # Prometheus deletes metrics, and Tempo deletes traces, older than this.
  metricsRetention = "30d";
  tracesRetention = "168h";
}
