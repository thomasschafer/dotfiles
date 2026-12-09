# Keeps background work from failing silently. The `agents-status` command (see
# tools/agents-status.sh) covers every launchd agent with KeepAlive set, plus every scheduled job
# registered in `agentsStatus.scheduledJobs`. Scheduled jobs report their runs with the
# `job-health` command (see tools/job-health.sh). The shell runs `agents-status --quiet` at startup,
# and a watchdog agent runs `agents-status --notify` every few hours, so a problem shows up as a
# macOS notification even when no terminal is open.
{
  config,
  pkgs,
  lib,
  ...
}:

let
  inherit (lib) mkOption types;

  stateDir = "${config.home.homeDirectory}/.local/state/job-health";

  kept = lib.filterAttrs (_: agent: agent.enable && agent.config.KeepAlive != null) (
    config.launchd.agents
  );
  agentsFile = pkgs.writeText "agents" (
    lib.concatStrings (
      lib.mapAttrsToList (
        name: agent: "${name}\t${agent.config.Label}\t${agent.config.StandardOutPath}\n"
      ) kept
    )
  );
  jobsFile = pkgs.writeText "scheduled-jobs" (
    lib.concatStrings (
      lib.mapAttrsToList (
        name: job: "${name}\t${toString job.maxAgeDays}\t${job.logs}\n"
      ) config.agentsStatus.scheduledJobs
    )
  );

  jobHealth = pkgs.writeShellScriptBin "job-health" ''
    export PATH="${lib.makeBinPath [ pkgs.terminal-notifier ]}:$PATH"
    export JOB_HEALTH_JOBS_FILE=${jobsFile}
    export JOB_HEALTH_STATE_DIR=${lib.escapeShellArg stateDir}
    exec ${lib.getExe pkgs.bash} ${../tools/job-health.sh} "$@"
  '';
  agentsStatus = pkgs.writeShellScriptBin "agents-status" ''
    export PATH="${lib.makeBinPath [ jobHealth ]}:$PATH"
    export AGENTS_FILE=${agentsFile}
    exec ${lib.getExe pkgs.bash} ${../tools/agents-status.sh} "$@"
  '';
in
{
  options.agentsStatus = {
    scheduledJobs = mkOption {
      description = ''
        Scheduled jobs whose health agents-status reports. Each job runs `job-health succeeded
        <name>` after a successful run and `job-health failed <name> <message>` when a run fails.
      '';
      default = { };
      type = types.attrsOf (
        types.submodule {
          options = {
            maxAgeDays = mkOption {
              type = types.ints.positive;
              description = "Days without a successful run after which the job counts as overdue.";
            };
            logs = mkOption {
              type = types.str;
              description = "Where the job's logs are, shown in alerts.";
            };
          };
        }
      );
    };

    jobHealthPackage = mkOption {
      type = types.package;
      readOnly = true;
      default = jobHealth;
      description = "The job-health command, for scheduled jobs to put on their PATH.";
    };
  };

  config = {
    home.packages = [
      agentsStatus
      jobHealth
    ];

    # launchd can't open its log file if the directory doesn't exist yet.
    home.activation.createJobHealthStateDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD mkdir -p ${lib.escapeShellArg stateDir}
    '';

    # launchd runs a StartInterval job on wake if the interval passed during sleep, and RunAtLoad
    # covers login.
    launchd.agents.agents-watchdog = {
      enable = true;
      config = {
        ProgramArguments = [
          (lib.getExe agentsStatus)
          "--notify"
        ];
        StartInterval = 6 * 3600;
        RunAtLoad = true;
        ProcessType = "Background";
        StandardOutPath = "${stateDir}/watchdog.log";
        StandardErrorPath = "${stateDir}/watchdog.log";
      };
    };
  };
}
