# The background job behind `proj` (see ~/Development/Personal/herdr-projects): every minute it
# announces due reminders, delivers messages waiting for a coordinator, and saves projects' notes.
# home.nix installs `proj` and its Herdr mod.
{
  config,
  pkgs,
  lib,
  ...
}:

let
  home = config.home.homeDirectory;
  background = import ./background-app.nix { inherit config lib; };
  stateDir = background.stateDir "proj";
  log = "${stateDir}/tick.log";

  tick = pkgs.writeShellScript "proj-tick" ''
    # Not set up on this machine yet: `proj init` makes it.
    [ -d "${home}/Development/projects/.git" ] || exit 0
    if error=$(proj tick 2>&1); then
      job-health succeeded proj
    else
      echo "$(date '+%F %T') $error" >&2
      job-health failed proj "$error"
      exit 1
    fi
  '';
in
{
  home.activation.createProjStateDir = background.createStateDir "proj";

  agentsStatus.scheduledJobs.proj = {
    maxAgeDays = 1;
    logs = log;
  };

  launchd.agents.proj = {
    enable = true;
    config = {
      ProgramArguments = [ "${tick}" ];
      StartInterval = 60;
      RunAtLoad = true;
      ProcessType = "Background";
      StandardOutPath = log;
      StandardErrorPath = log;
      EnvironmentVariables.PATH = lib.concatStringsSep ":" (
        [
          "${home}/.cargo/bin"
          "${home}/.local/bin"
          (lib.makeBinPath [
            config.agentsStatus.jobHealthPackage
            pkgs.git
            pkgs.openssh
          ])
        ]
        ++ background.systemPath
      );
    };
  };
}
