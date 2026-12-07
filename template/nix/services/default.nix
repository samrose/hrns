# The services: one process-compose definition and the `stack` command.
#
# Every port and every volume setting comes from ../settings.nix.
# Every service listens on 127.0.0.1 only.
# All state goes below `settings.stateDir` in the project.
{
  pkgs,
  settings,
  pinned,
}:
let
  lib = pkgs.lib;
  p = settings.ports;

  # kandevAgentctl -> KANDEV_AGENTCTL
  upperSnake = s: lib.toUpper (lib.concatMapStrings (c: if lib.toUpper c == c && lib.toLower c != c then "_${c}" else c) (lib.stringToCharacters s));

  # Environment for every service and for the configuration files in observability/.
  staticEnv =
    lib.mapAttrs' (name: port: lib.nameValuePair "STACK_PORT_${upperSnake name}" (toString port)) p
    // {
      STACK_LOGS_RETENTION = settings.logs.retention;
      STACK_TRACES_RETENTION = settings.tracesRetention;
      STACK_METRICS_RETENTION = settings.metricsRetention;
      STACK_GITHUB_SCRAPE_INTERVAL = settings.github.scrapeInterval;
      CILOGS_CONCLUSIONS = settings.logs.conclusions;
      CILOGS_MAX_RUN_BYTES = toString settings.logs.maxRunBytes;
      CILOGS_POLL_INTERVAL = settings.logs.pollInterval;
      CILOGS_LOOKBACK = settings.logs.lookback;
      CILOGS_LISTEN = "127.0.0.1:${toString p.logCollector}";
      CILOGS_OTLP_ENDPOINT = "http://127.0.0.1:${toString p.otlpHttp}";
    };

  # The committed configuration files, as a store path. For work on a
  # dashboard, STACK_OBSERVABILITY_DIR can point at the working copy.
  observability = ../../observability;

  script = name: text: "${pkgs.writeShellScript "stack-${name}" text}";

  http = port: path: {
    http_get = {
      host = "127.0.0.1";
      scheme = "http";
      inherit port path;
    };
    initial_delay_seconds = 1;
    period_seconds = 2;
    timeout_seconds = 2;
    failure_threshold = 60;
  };

  service =
    {
      command,
      ready,
      after ? [ ],
      description,
    }:
    {
      inherit command description;
      working_dir = "\${STACK_ROOT}";
      readiness_probe = ready;
      depends_on = lib.genAttrs after (_: {
        condition = "process_healthy";
      });
      availability = {
        restart = "on_failure";
        backoff_seconds = 5;
        max_restarts = 5;
      };
      shutdown.timeout_seconds = 20;
    };

  processes = {
    # ---- Stores (first) ------------------------------------------------------
    prometheus = service {
      description = "Metric store";
      ready = http p.prometheus "/-/ready";
      command = script "prometheus" ''
        exec ${lib.getExe' pkgs.prometheus "prometheus"} \
          --config.file="$STACK_OBSERVABILITY_DIR/prometheus.yaml" \
          --storage.tsdb.path="$STACK_STATE_DIR/prometheus" \
          --storage.tsdb.retention.time="$STACK_METRICS_RETENTION" \
          --web.listen-address="127.0.0.1:$STACK_PORT_PROMETHEUS" \
          --web.enable-otlp-receiver \
          --log.level=warn
      '';
    };

    tempo = service {
      description = "Trace store";
      ready = http p.tempo "/ready";
      command = script "tempo" ''
        exec ${lib.getExe' pkgs.tempo "tempo"} \
          -config.file="$STACK_OBSERVABILITY_DIR/tempo.yaml" \
          -config.expand-env=true
      '';
    };

    loki = service {
      description = "Log store";
      ready = http p.loki "/ready";
      command = script "loki" ''
        exec ${lib.getExe' pkgs.grafana-loki "loki"} \
          -config.file="$STACK_OBSERVABILITY_DIR/loki.yaml" \
          -config.expand-env=true \
          -target=all
      '';
    };

    # ---- Collector (after the stores) ----------------------------------------
    otelcol = service {
      description = "OpenTelemetry Collector with the GitHub receiver";
      after = [
        "prometheus"
        "tempo"
        "loki"
      ];
      ready = http p.collectorHealth "/";
      command = script "otelcol" ''
        export GITHUB_WEBHOOK_SECRET="''${GITHUB_WEBHOOK_SECRET:-}"
        configs=(--config="$STACK_OBSERVABILITY_DIR/otelcol.yaml")
        if [ -n "''${GITHUB_TOKEN:-}" ] && [ "$STACK_GITHUB_OWNER" != "none" ]; then
          configs+=(--config="$STACK_OBSERVABILITY_DIR/otelcol-scrape.yaml")
        else
          echo "GITHUB_TOKEN is not set (or no repository is known): the version-control metric scrape is off."
        fi
        exec ${lib.getExe' pkgs.opentelemetry-collector-contrib "otelcol-contrib"} "''${configs[@]}"
      '';
    };

    # ---- Log collector (after the Collector) ---------------------------------
    ci-log-collector = service {
      description = "Sends GitHub Actions job logs to the Collector";
      after = [ "otelcol" ];
      ready = http p.logCollector "/healthz";
      command = script "ci-log-collector" ''
        export CILOGS_STATE_DIR="$STACK_STATE_DIR/ci-log-collector"
        exec ${lib.getExe pinned.ci-log-collector}
      '';
    };

    # ---- Grafana (last) --------------------------------------------------------
    grafana = service {
      description = "Dashboards";
      after = [ "ci-log-collector" ];
      ready = http p.grafana "/api/health";
      command = script "grafana" ''
        mkdir -p "$STACK_STATE_DIR/grafana/data" "$STACK_STATE_DIR/grafana/log"
        export GF_PATHS_DATA="$STACK_STATE_DIR/grafana/data"
        export GF_PATHS_LOGS="$STACK_STATE_DIR/grafana/log"
        export GF_PATHS_PLUGINS="$STACK_STATE_DIR/grafana/plugins"
        export GF_PATHS_PROVISIONING="$STACK_OBSERVABILITY_DIR/grafana/provisioning"
        export GRAFANA_DASHBOARDS_DIR="$STACK_OBSERVABILITY_DIR/grafana/dashboards"
        export GF_SERVER_HTTP_ADDR=127.0.0.1
        export GF_SERVER_HTTP_PORT="$STACK_PORT_GRAFANA"
        # Local use on 127.0.0.1 only: no login, the visitor is an administrator.
        export GF_AUTH_ANONYMOUS_ENABLED=true
        export GF_AUTH_ANONYMOUS_ORG_ROLE=Admin
        export GF_AUTH_DISABLE_LOGIN_FORM=true
        # No calls to grafana.com, and no plugin download at run time.
        export GF_ANALYTICS_REPORTING_ENABLED=false
        export GF_ANALYTICS_CHECK_FOR_UPDATES=false
        export GF_ANALYTICS_CHECK_FOR_PLUGIN_UPDATES=false
        export GF_PLUGINS_PREINSTALL_DISABLED=true
        export GF_NEWS_NEWS_FEED_ENABLED=false
        export GF_LOG_LEVEL=warn
        exec ${pinned.grafana}/bin/grafana server --homepath "${pinned.grafana.homepath}"
      '';
    };

    # ---- Task board ------------------------------------------------------------
    kandev = service {
      description = "Task board that runs agents in git worktrees";
      ready = http p.kandev "/ready";
      command = script "kandev" ''
        export KANDEV_HOME_DIR="$STACK_STATE_DIR/kandev"
        export AGENTCTL_PORT="$STACK_PORT_KANDEV_AGENTCTL"
        export KANDEV_NO_BROWSER=1
        mkdir -p "$KANDEV_HOME_DIR"
        # Kandev reads ./config.yaml of its working directory. Its state
        # directory is the working directory, so that a config.yaml of the
        # project is not read as Kandev configuration.
        cd "$KANDEV_HOME_DIR"
        exec ${lib.getExe pinned.kandev} run --port "$STACK_PORT_KANDEV" --headless
      '';
    };

    # ---- Architecture model ------------------------------------------------------
    structurizr = service {
      description = "Structurizr diagrams of docs/architecture";
      ready = http p.structurizr "/health";
      command = script "structurizr" ''
        # Structurizr writes workspace.json and .structurizr/ into its data
        # directory. The data directory is in the state directory and holds
        # links to the files of docs/architecture, which stays clean.
        data="$STACK_STATE_DIR/structurizr"
        mkdir -p "$data"
        ${pkgs.findutils}/bin/find "$data" -maxdepth 1 -type l -delete
        if [ ! -f "$STACK_ROOT/docs/architecture/workspace.dsl" ]; then
          echo "docs/architecture/workspace.dsl does not exist." >&2
          exit 1
        fi
        for entry in "$STACK_ROOT"/docs/architecture/*; do
          ln -s "$entry" "$data/$(basename "$entry")"
        done
        export STRUCTURIZR_JAVA_OPTS="-Dserver.port=$STACK_PORT_STRUCTURIZR -Dserver.address=127.0.0.1"
        exec ${lib.getExe pinned.structurizr} local "$data"
      '';
    };

    structurizr-mcp = service {
      description = "Structurizr MCP server for Claude Code (HTTP)";
      # The endpoint accepts only POST. Any HTTP answer means that it is up.
      ready = {
        exec.command = "${pkgs.curl}/bin/curl -s -o /dev/null -m 2 http://127.0.0.1:${toString p.structurizrMcp}/mcp";
        initial_delay_seconds = 2;
        period_seconds = 2;
        timeout_seconds = 3;
        failure_threshold = 60;
      };
      command = script "structurizr-mcp" ''
        export STRUCTURIZR_MCP_JAVA_OPTS="-Dserver.port=$STACK_PORT_STRUCTURIZR_MCP -Dserver.address=127.0.0.1"
        exec ${lib.getExe pinned.structurizr-mcp} -dsl -mermaid -plantuml
      '';
    };
  };

  composeFile = pkgs.writeText "process-compose.json" (
    builtins.toJSON {
      version = "0.5";
      log_level = "info";
      inherit processes;
    }
  );

  url = port: path: "http://127.0.0.1:${toString port}${path}";

  # NAME=value lines for `stack env`, and for scripts and agents.
  urls = {
    STACK_KANDEV_URL = url p.kandev "";
    STACK_STRUCTURIZR_URL = url p.structurizr "";
    STRUCTURIZR_MCP_URL = url p.structurizrMcp "/mcp";
    STACK_GRAFANA_URL = url p.grafana "";
    STACK_PROMETHEUS_URL = url p.prometheus "";
    STACK_LOKI_URL = url p.loki "";
    STACK_TEMPO_URL = url p.tempo "";
    STACK_OTLP_HTTP_URL = url p.otlpHttp "";
    STACK_OTLP_GRPC_ENDPOINT = "127.0.0.1:${toString p.otlpGrpc}";
    STACK_WEBHOOK_URL = url p.webhook "/events";
    STACK_LOG_WEBHOOK_URL = url p.logCollector "/webhook";
  };

  exports = env: lib.concatStringsSep "\n" (lib.mapAttrsToList (n: v: "export ${n}=${lib.escapeShellArg v}") env);

  stack = pkgs.writeShellApplication {
    name = "stack";
    runtimeInputs = [
      pkgs.process-compose
      pkgs.git
      pkgs.coreutils
      pkgs.gnused
    ];
    text = ''
      # Starts and stops the services of the development environment.
      root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
      # Kandev does not accept a state path with a symbolic link in it.
      root="$(cd "$root" && pwd -P)"
      export STACK_ROOT="$root"
      export STACK_STATE_DIR="$root/${settings.stateDir}"
      export STACK_OBSERVABILITY_DIR="''${STACK_OBSERVABILITY_DIR:-${observability}}"
      ${exports staticEnv}
      ${exports urls}

      # The repositories to watch: nix/settings.nix, or the `origin` remote.
      repos=${lib.escapeShellArg (lib.concatStringsSep "," settings.github.repositories)}
      if [ -z "$repos" ]; then
        origin="$(git -C "$root" remote get-url origin 2>/dev/null || true)"
        repos="$(printf '%s' "$origin" | sed -nE 's#^(https://|ssh://git@|git@)github\.com[:/]([^/]+/[^/]+)$#\2#p' | sed -E 's#\.git$##')"
      fi
      export CILOGS_REPOSITORIES="''${CILOGS_REPOSITORIES:-$repos}"
      if [ -n "$CILOGS_REPOSITORIES" ]; then
        first="''${CILOGS_REPOSITORIES%%,*}"
        export STACK_GITHUB_OWNER="''${first%%/*}"
        export STACK_GITHUB_SEARCH_QUERY="repo:''${CILOGS_REPOSITORIES//,/ repo:}"
      else
        export STACK_GITHUB_OWNER="none"
        export STACK_GITHUB_SEARCH_QUERY=""
      fi

      pc=(process-compose --port ${toString p.processCompose})

      print_urls() {
        cat <<TEXT
      Kandev (task board):        $STACK_KANDEV_URL
      Structurizr (diagrams):     $STACK_STRUCTURIZR_URL
      Structurizr MCP server:     $STRUCTURIZR_MCP_URL
      Grafana (CI dashboards):    $STACK_GRAFANA_URL
      Prometheus (metrics):       $STACK_PROMETHEUS_URL
      Loki (logs):                $STACK_LOKI_URL
      Tempo (traces):             $STACK_TEMPO_URL
      Collector OTLP (HTTP):      $STACK_OTLP_HTTP_URL
      GitHub webhook (traces):    $STACK_WEBHOOK_URL
      GitHub webhook (logs):      $STACK_LOG_WEBHOOK_URL
      Repositories:               ''${CILOGS_REPOSITORIES:-(none: no GitHub origin remote, and nix/settings.nix has no list)}
      State directory:            $STACK_STATE_DIR
      TEXT
      }

      case "''${1:-help}" in
        up)
          mkdir -p "$STACK_STATE_DIR"
          # macOS limits the path of a Unix socket to 103 bytes. Kandev makes
          # one at <state>/kandev/supervisor/control.sock.
          socket="$STACK_STATE_DIR/kandev/supervisor/control.sock"
          if [ "''${#socket}" -gt 100 ]; then
            echo "stack: the project path is too long for Kandev (socket path of ''${#socket} bytes, limit 100):" >&2
            echo "  $socket" >&2
            echo "  Move the project to a shorter path." >&2
            exit 1
          fi
          if "''${pc[@]}" process list >/dev/null 2>&1; then
            echo "stack: the services are already up. Use 'stack status' or 'stack down'."
            exit 0
          fi
          dotenv=(--disable-dotenv)
          if [ -f "$root/.env" ]; then
            dotenv=(--env "$root/.env")
          else
            echo "stack: no .env file. GitHub scrape and log collection are off (see .env.example)."
          fi
          "''${pc[@]}" up --config ${composeFile} --detached --log-file "$STACK_STATE_DIR/process-compose.log" "''${dotenv[@]}"
          echo "stack: started. 'stack status' shows when each service is ready."
          print_urls
          ;;
        down)
          "''${pc[@]}" down || echo "stack: the services are not up."
          ;;
        status)
          "''${pc[@]}" process list --output wide
          ;;
        wait)
          # Waits until every service is ready (maximum: the number of seconds in $2, default 180).
          deadline=$(( $(date +%s) + ''${2:-180} ))
          while :; do
            state="$("''${pc[@]}" process list --output json 2>/dev/null || echo '[]')"
            total=$(printf '%s' "$state" | grep -c '"name"' || true)
            ready=$(printf '%s' "$state" | grep -c '"is_ready": *"Ready"' || true)
            if [ "$total" -gt 0 ] && [ "$ready" -eq "$total" ]; then
              echo "stack: all $total services are ready."
              exit 0
            fi
            if [ "$(date +%s)" -ge "$deadline" ]; then
              echo "stack: only $ready of $total services are ready." >&2
              "''${pc[@]}" process list --output wide >&2 || true
              exit 1
            fi
            sleep 2
          done
          ;;
        attach)
          "''${pc[@]}" attach
          ;;
        logs)
          if [ -z "''${2:-}" ]; then
            echo "usage: stack logs <service>" >&2
            exit 2
          fi
          "''${pc[@]}" process logs "$2" "''${@:3}"
          ;;
        restart)
          "''${pc[@]}" process restart "''${2:?usage: stack restart <service>}"
          ;;
        urls)
          print_urls
          ;;
        env)
          # NAME=value lines for scripts and agents.
          env | grep -E '^(STACK_|STRUCTURIZR_MCP_URL=|CILOGS_REPOSITORIES=)' | sort
          ;;
        *)
          cat <<'TEXT'
      usage: stack <command>

        up                 start all services in the background
        down               stop all services
        status             show each service and its state
        wait [seconds]     wait until every service is ready
        attach             open the process-compose screen (press F10 to leave)
        logs <service>     show the output of one service (add -f to follow)
        restart <service>  restart one service
        urls               show the address of each service
        env                print the addresses as NAME=value lines

      Services: prometheus tempo loki otelcol ci-log-collector grafana kandev structurizr structurizr-mcp
      TEXT
          ;;
      esac
    '';
  };
in
{
  inherit stack composeFile urls;
}
