# The CI log collector: downloads the logs of completed GitHub Actions runs
# and sends the lines to the OpenTelemetry Collector (OTLP), which sends them
# to Loki. The GitHub receiver of the Collector does not supply log text.
#
# The source is in ./ci-log-collector. It uses only the Go standard library,
# so there is no vendor hash to update.
#
# The package also holds `fake-github`, a file-based copy of three GitHub API
# endpoints for the observability test.
{
  lib,
  buildGoModule,
}:
buildGoModule {
  pname = "ci-log-collector";
  version = "0.1.0";

  src = ./ci-log-collector;
  vendorHash = null;

  subPackages = [
    "."
    "cmd/fake-github"
  ];

  ldflags = [
    "-s"
    "-w"
  ];

  meta = {
    description = "Sends GitHub Actions job logs to an OpenTelemetry Collector";
    license = lib.licenses.mit;
    mainProgram = "ci-log-collector";
    platforms = lib.platforms.darwin ++ lib.platforms.linux;
  };
}
