# The services: one process-compose definition and the `hrns` command.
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
    lib.mapAttrs' (name: port: lib.nameValuePair "HRNS_PORT_${upperSnake name}" (toString port)) p
    // {
      HRNS_LOGS_RETENTION = settings.logs.retention;
      HRNS_TRACES_RETENTION = settings.tracesRetention;
      HRNS_METRICS_RETENTION = settings.metricsRetention;
      HRNS_GITHUB_SCRAPE_INTERVAL = settings.github.scrapeInterval;
      CILOGS_CONCLUSIONS = settings.logs.conclusions;
      CILOGS_MAX_RUN_BYTES = toString settings.logs.maxRunBytes;
      CILOGS_POLL_INTERVAL = settings.logs.pollInterval;
      CILOGS_LOOKBACK = settings.logs.lookback;
      CILOGS_LISTEN = "127.0.0.1:${toString p.logCollector}";
      CILOGS_OTLP_ENDPOINT = "http://127.0.0.1:${toString p.otlpHttp}";
    };

  # The committed configuration files, as a store path. For work on a
  # dashboard, HRNS_OBSERVABILITY_DIR can point at the working copy.
  observability = ../../observability;

  script = name: text: "${pkgs.writeShellScript "hrns-${name}" text}";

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
      working_dir = "\${HRNS_ROOT}";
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
          --config.file="$HRNS_OBSERVABILITY_DIR/prometheus.yaml" \
          --storage.tsdb.path="$HRNS_STATE_DIR/prometheus" \
          --storage.tsdb.retention.time="$HRNS_METRICS_RETENTION" \
          --web.listen-address="127.0.0.1:$HRNS_PORT_PROMETHEUS" \
          --web.enable-otlp-receiver \
          --log.level=warn
      '';
    };

    tempo = service {
      description = "Trace store";
      ready = http p.tempo "/ready";
      command = script "tempo" ''
        exec ${lib.getExe' pkgs.tempo "tempo"} \
          -config.file="$HRNS_OBSERVABILITY_DIR/tempo.yaml" \
          -config.expand-env=true
      '';
    };

    loki = service {
      description = "Log store";
      ready = http p.loki "/ready";
      command = script "loki" ''
        exec ${lib.getExe' pkgs.grafana-loki "loki"} \
          -config.file="$HRNS_OBSERVABILITY_DIR/loki.yaml" \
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
        configs=(--config="$HRNS_OBSERVABILITY_DIR/otelcol.yaml")
        if [ -n "''${GITHUB_TOKEN:-}" ] && [ "$HRNS_GITHUB_OWNER" != "none" ]; then
          configs+=(--config="$HRNS_OBSERVABILITY_DIR/otelcol-scrape.yaml")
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
        export CILOGS_STATE_DIR="$HRNS_STATE_DIR/ci-log-collector"
        exec ${lib.getExe pinned.ci-log-collector}
      '';
    };

    # ---- Grafana (last) --------------------------------------------------------
    grafana = service {
      description = "Dashboards";
      after = [ "ci-log-collector" ];
      ready = http p.grafana "/api/health";
      command = script "grafana" ''
        mkdir -p "$HRNS_STATE_DIR/grafana/data" "$HRNS_STATE_DIR/grafana/log"
        export GF_PATHS_DATA="$HRNS_STATE_DIR/grafana/data"
        export GF_PATHS_LOGS="$HRNS_STATE_DIR/grafana/log"
        export GF_PATHS_PLUGINS="$HRNS_STATE_DIR/grafana/plugins"
        export GF_PATHS_PROVISIONING="$HRNS_OBSERVABILITY_DIR/grafana/provisioning"
        export GRAFANA_DASHBOARDS_DIR="$HRNS_OBSERVABILITY_DIR/grafana/dashboards"
        export GF_SERVER_HTTP_ADDR=127.0.0.1
        export GF_SERVER_HTTP_PORT="$HRNS_PORT_GRAFANA"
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
        export KANDEV_HOME_DIR="$HRNS_STATE_DIR/kandev"
        export AGENTCTL_PORT="$HRNS_PORT_KANDEV_AGENTCTL"
        export KANDEV_NO_BROWSER=1
        mkdir -p "$KANDEV_HOME_DIR"
        # Kandev reads ./config.yaml of its working directory. Its state
        # directory is the working directory, so that a config.yaml of the
        # project is not read as Kandev configuration.
        cd "$KANDEV_HOME_DIR"
        exec ${lib.getExe pinned.kandev} run --port "$HRNS_PORT_KANDEV" --headless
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
        data="$HRNS_STATE_DIR/structurizr"
        mkdir -p "$data"
        ${pkgs.findutils}/bin/find "$data" -maxdepth 1 -type l -delete
        if [ ! -f "$HRNS_ARCHITECTURE_DIR/workspace.dsl" ]; then
          echo "$HRNS_ARCHITECTURE_DIR/workspace.dsl does not exist." >&2
          exit 1
        fi
        for entry in "$HRNS_ARCHITECTURE_DIR"/*; do
          ln -s "$entry" "$data/$(basename "$entry")"
        done
        export STRUCTURIZR_JAVA_OPTS="-Dserver.port=$HRNS_PORT_STRUCTURIZR -Dserver.address=127.0.0.1"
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
        export STRUCTURIZR_MCP_JAVA_OPTS="-Dserver.port=$HRNS_PORT_STRUCTURIZR_MCP -Dserver.address=127.0.0.1"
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

  # NAME=value lines for `hrns env`, and for scripts and agents.
  urls = {
    HRNS_KANDEV_URL = url p.kandev "";
    HRNS_STRUCTURIZR_URL = url p.structurizr "";
    STRUCTURIZR_MCP_URL = url p.structurizrMcp "/mcp";
    HRNS_GRAFANA_URL = url p.grafana "";
    HRNS_PROMETHEUS_URL = url p.prometheus "";
    HRNS_LOKI_URL = url p.loki "";
    HRNS_TEMPO_URL = url p.tempo "";
    HRNS_OTLP_HTTP_URL = url p.otlpHttp "";
    HRNS_OTLP_GRPC_ENDPOINT = "127.0.0.1:${toString p.otlpGrpc}";
    HRNS_WEBHOOK_URL = url p.webhook "/events";
    HRNS_LOG_WEBHOOK_URL = url p.logCollector "/webhook";
  };

  exports = env: lib.concatStringsSep "\n" (lib.mapAttrsToList (n: v: "export ${n}=${lib.escapeShellArg v}") env);

  hrns = pkgs.writeShellApplication {
    name = "hrns";
    runtimeInputs = [
      pkgs.process-compose
      pkgs.git
      pkgs.coreutils
      pkgs.gnused
      pkgs.gawk
    ];
    # `nix` comes from the PATH of the user (for `hrns shell`).
    excludeShellChecks = [ "SC2016" ];
    text = ''
      # Starts and stops the services of the development environment.
      # HRNS_HOME: the directory of the environment (flake, .env, state).
      # `hrns shell` sets it, because that shell is in a different directory.
      root="''${HRNS_HOME:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"

      # The list of projects: one line for each project, "name<TAB>path".
      # The file is local to this machine and git-ignored.
      projects_file="$root/.hrns-projects"

      # Prints the directory for a project name or a path.
      resolve() {
        local found=""
        if [ -f "$projects_file" ]; then
          found="$(awk -F '\t' -v n="$1" '$1 == n { print $2 }' "$projects_file")"
        fi
        if [ -n "$found" ]; then
          if [ ! -d "$found" ]; then
            echo "hrns: the directory of project '$1' does not exist: $found" >&2
            return 1
          fi
          printf '%s\n' "$found"
        elif [ -d "$1" ]; then
          (cd "$1" && pwd -P)
        else
          echo "hrns: '$1' is not a project name (see 'hrns projects') and not a directory." >&2
          return 1
        fi
      }

      # Prints "owner/name" if the origin remote of a directory is on GitHub.
      github_repo() {
        { git -C "$1" remote get-url origin 2>/dev/null || true; } \
          | sed -nE 's#^(https://|ssh://git@|git@)github\.com[:/]([^/]+/[^/]+)$#\2#p' | sed -E 's#\.git$##'
      }

      # --project <name or path>: the code is in a different directory.
      if [ "''${1:-}" = "--project" ]; then
        HRNS_PROJECT="$(resolve "''${2:?usage: hrns --project <name or path> <command>}")"
        shift 2
      fi
      export HRNS_PROJECT="''${HRNS_PROJECT:-}"
      user_repos="''${CILOGS_REPOSITORIES:-}"
      # Kandev does not accept a state path with a symbolic link in it.
      root="$(cd "$root" && pwd -P)"
      export HRNS_ROOT="$root"
      # The code directory: the origin remote and the architecture model come from it.
      code="''${HRNS_PROJECT:-$root}"
      if [ -f "$code/docs/architecture/workspace.dsl" ]; then
        export HRNS_ARCHITECTURE_DIR="$code/docs/architecture"
      else
        export HRNS_ARCHITECTURE_DIR="$root/docs/architecture"
      fi
      export HRNS_STATE_DIR="$root/${settings.stateDir}"
      export HRNS_OBSERVABILITY_DIR="''${HRNS_OBSERVABILITY_DIR:-${observability}}"
      ${exports staticEnv}
      ${exports urls}

      # The repositories to watch: nix/settings.nix, or the `origin` remote.
      repos=${lib.escapeShellArg (lib.concatStringsSep "," settings.github.repositories)}
      if [ -z "$repos" ]; then
        # The code directory and each project in the list.
        dirs=("$code")
        if [ -f "$projects_file" ]; then
          while IFS=$'\t' read -r _ path; do
            if [ -d "$path" ]; then
              dirs+=("$path")
            fi
          done < "$projects_file"
        fi
        repos="$(for d in "''${dirs[@]}"; do github_repo "$d"; done | awk 'NF && !seen[$0]++' | paste -sd, -)"
      fi
      export CILOGS_REPOSITORIES="''${CILOGS_REPOSITORIES:-$repos}"
      if [ -n "$CILOGS_REPOSITORIES" ]; then
        first="''${CILOGS_REPOSITORIES%%,*}"
        export HRNS_GITHUB_OWNER="''${first%%/*}"
        export HRNS_GITHUB_SEARCH_QUERY="repo:''${CILOGS_REPOSITORIES//,/ repo:}"
      else
        export HRNS_GITHUB_OWNER="none"
        export HRNS_GITHUB_SEARCH_QUERY=""
      fi

      pc=(process-compose --port ${toString p.processCompose})

      print_urls() {
        cat <<TEXT
      Kandev (task board):        $HRNS_KANDEV_URL
      Structurizr (diagrams):     $HRNS_STRUCTURIZR_URL
      Structurizr MCP server:     $STRUCTURIZR_MCP_URL
      Grafana (CI dashboards):    $HRNS_GRAFANA_URL
      Prometheus (metrics):       $HRNS_PROMETHEUS_URL
      Loki (logs):                $HRNS_LOKI_URL
      Tempo (traces):             $HRNS_TEMPO_URL
      Collector OTLP (HTTP):      $HRNS_OTLP_HTTP_URL
      GitHub webhook (traces):    $HRNS_WEBHOOK_URL
      GitHub webhook (logs):      $HRNS_LOG_WEBHOOK_URL
      Repositories:               ''${CILOGS_REPOSITORIES:-(none: no GitHub origin remote, and nix/settings.nix has no list)}
      State directory:            $HRNS_STATE_DIR
      Code directory:             $code
      Architecture model:         $HRNS_ARCHITECTURE_DIR/workspace.dsl
      TEXT
      }

      case "''${1:-help}" in
        add)
          # hrns add <path> [name]: the default name is the directory name.
          dir="$(cd "''${2:?usage: hrns add <path> [name]}" && pwd -P)"
          name="''${3:-$(basename "$dir")}"
          case "$name" in
            */* | "" | -*)
              echo "hrns: '$name' is not a valid project name (no '/', no '-' at the start)." >&2
              exit 2
              ;;
          esac
          touch "$projects_file"
          if awk -F '\t' -v n="$name" '$1 == n { found = 1 } END { exit !found }' "$projects_file"; then
            echo "hrns: a project with the name '$name' exists. Use 'hrns remove $name' first, or give a different name." >&2
            exit 1
          fi
          printf '%s\t%s\n' "$name" "$dir" >> "$projects_file"
          echo "hrns: added project '$name' at $dir"
          if ! git -C "$dir" rev-parse --show-toplevel >/dev/null 2>&1; then
            echo "hrns: note: $dir is not a git repository. Nix copies the full directory for each shell."
          fi
          if "''${pc[@]}" process list >/dev/null 2>&1 && [ -n "$(github_repo "$dir")" ]; then
            echo "hrns: the services are up. Run 'hrns down' and 'hrns up' to watch $(github_repo "$dir")."
          fi
          ;;
        remove)
          name="''${2:?usage: hrns remove <name>}"
          if [ ! -f "$projects_file" ] || ! awk -F '\t' -v n="$name" '$1 == n { found = 1 } END { exit !found }' "$projects_file"; then
            echo "hrns: no project has the name '$name'." >&2
            exit 1
          fi
          awk -F '\t' -v n="$name" '$1 != n' "$projects_file" > "$projects_file.tmp"
          mv "$projects_file.tmp" "$projects_file"
          echo "hrns: removed project '$name' from the list. The directory is not changed."
          ;;
        projects)
          if [ ! -s "$projects_file" ]; then
            echo "hrns: no projects. Add one with: hrns add <path> [name]"
            exit 0
          fi
          while IFS=$'\t' read -r name path; do
            repo="$(github_repo "$path" || true)"
            state=""
            if [ ! -d "$path" ]; then
              state="  (the directory does not exist)"
            fi
            printf '%-20s %s%s%s\n' "$name" "$path" "''${repo:+  [GitHub: $repo]}" "$state"
          done < "$projects_file"
          ;;
        shell)
          # Opens a shell with the toolchain of the code at <path>.
          # Nix copies the git-tracked files of <path> to the Nix store and
          # reads the version files there. This is pure evaluation.
          dir="$(resolve "''${2:?usage: hrns shell <name or path> [command...]}")"
          if top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)"; then
            top="$(cd "$top" && pwd -P)"
            ref="git+file://$top"
            if [ "$dir" != "$top" ]; then
              echo "hrns: $dir is a subdirectory. The toolchain comes from the repository root: $top" >&2
            fi
          else
            echo "hrns: $dir is not in a git repository. Nix copies the full directory." >&2
            ref="path:$dir"
          fi
          cmd=()
          if [ "$#" -gt 2 ]; then
            cmd=(--command "''${@:3}")
          fi
          # The new shell finds the repositories of the code directory again.
          if [ -z "$user_repos" ]; then
            unset CILOGS_REPOSITORIES
          fi
          export HRNS_HOME="$root" HRNS_PROJECT="$dir"
          exec nix develop "$root" --override-input project "$ref" "''${cmd[@]}"
          ;;
        up)
          mkdir -p "$HRNS_STATE_DIR"
          # macOS limits the path of a Unix socket to 103 bytes. Kandev makes
          # one at <state>/kandev/supervisor/control.sock.
          socket="$HRNS_STATE_DIR/kandev/supervisor/control.sock"
          if [ "''${#socket}" -gt 100 ]; then
            echo "hrns: the project path is too long for Kandev (socket path of ''${#socket} bytes, limit 100):" >&2
            echo "  $socket" >&2
            echo "  Move the project to a shorter path." >&2
            exit 1
          fi
          if "''${pc[@]}" process list >/dev/null 2>&1; then
            echo "hrns: the services are already up. Use 'hrns status' or 'hrns down'."
            exit 0
          fi
          dotenv=(--disable-dotenv)
          if [ -f "$root/.env" ]; then
            dotenv=(--env "$root/.env")
          else
            echo "hrns: no .env file. GitHub scrape and log collection are off (see .env.example)."
          fi
          "''${pc[@]}" up --config ${composeFile} --detached --log-file "$HRNS_STATE_DIR/process-compose.log" "''${dotenv[@]}"
          echo "hrns: started. 'hrns status' shows when each service is ready."
          print_urls
          ;;
        down)
          "''${pc[@]}" down || echo "hrns: the services are not up."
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
              echo "hrns: all $total services are ready."
              exit 0
            fi
            if [ "$(date +%s)" -ge "$deadline" ]; then
              echo "hrns: only $ready of $total services are ready." >&2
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
            echo "usage: hrns logs <service>" >&2
            exit 2
          fi
          "''${pc[@]}" process logs "$2" "''${@:3}"
          ;;
        restart)
          "''${pc[@]}" process restart "''${2:?usage: hrns restart <service>}"
          ;;
        urls)
          print_urls
          ;;
        env)
          # NAME=value lines for scripts and agents.
          env | grep -E '^(HRNS_|STRUCTURIZR_MCP_URL=|CILOGS_REPOSITORIES=)' | sort
          ;;
        *)
          cat <<'TEXT'
      usage: hrns [--project <name or path>] <command>

        add <path> [name]  add a project (code in a different directory) to the list
        remove <name>      remove a project from the list (the directory stays)
        projects           show the list of projects
        shell <name|path> [cmd]
                           open a shell with the toolchain of that project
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
  inherit hrns composeFile urls;
}
