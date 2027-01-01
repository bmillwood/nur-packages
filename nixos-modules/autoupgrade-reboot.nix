{ config, lib, pkgs, ... }:
let
  cfg = config.services.autoupgrade-reboot;
  inherit (lib) mkOption types;
in
{
  options = {
    services.autoupgrade-reboot = {
      enable = lib.mkEnableOption ''
        periodically updating the pinned dependencies of /etc/nixos, building
        the result as the default boot entry, committing it, and rebooting
        into it
      '';
      sendmail = mkOption {
        type = types.package;
      };
      recipient = mkOption {
        type = types.str;
      };
      gitAuthor = mkOption {
        type = types.str;
      };
      schedule = mkOption {
        type = types.str;
      };
      updateCommand = mkOption {
        type = types.str;
        default = "git submodule update --remote";
        example = lib.literalExpression ''
          # npins needs nix on its PATH
          "PATH=''${config.nix.package}/bin:$PATH ''${lib.getExe pkgs.npins} update"
        '';
        description = ''
          Shell command, run in /etc/nixos, that updates the pinned
          dependencies in the working tree, without committing.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.autoupgrade-reboot = {
      serviceConfig = {
        Type = "oneshot";
      };
      # this script is frequently changed by upgrade, so restartIfChanged leads to
      # it invoking itself
      restartIfChanged = false;
      path = [
        pkgs.git
        pkgs.nixos-rebuild
        pkgs.openssh # for git commit signing
        cfg.sendmail
        pkgs.which
      ];
      environment = {
        NIX_PATH = builtins.concatStringsSep ":" config.nix.nixPath;
        HOME = "/root"; # attempting to fix git not reading /root/.gitconfig
      };
      script = ''
        set -ux -o pipefail
        cd /etc/nixos
        mkdir -p /root/upgrades
        log=/root/upgrades/$(date --iso-8601=seconds)
        set +e # still send the e-mail if it fails
        {
          git diff-index --exit-code HEAD \
            && ${cfg.updateCommand} \
            && ! git diff-index --exit-code HEAD \
            && time nixos-rebuild --install-bootloader --no-build-output boot \
            && git commit -am autoupgrade --author="${cfg.gitAuthor}"
        } &> "$log"
        status=$?
        set -e

        sendfile() {
          {
            echo "To: $1"
            echo "Subject: autoupgrade-reboot exited $status: $log"
            echo "MIME-Version: 1.0"
            echo "Content-Type: text/plain; charset=UTF-8"
            # base64-encode because long lines are invalid in SMTP and msmtp
            # appears to not enforce this on the client side, which (I think)
            # led to the DKIM signature being computed and *then* the lines
            # being rewrapped to be short enough, so the signature didn't match
            echo "Content-Transfer-Encoding: base64"
            echo
            base64 "$log"
          } | sendmail -t "$1"
        }
        sendfile "${cfg.recipient}" "$log"
        # nonzero status includes "nothing to upgrade", so this only reboots
        # into a generation that was just built and committed
        if [ "$status" -eq 0 ]; then
          systemctl reboot
        fi
      '';
    };
    systemd.timers.autoupgrade-reboot = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.schedule;
        Unit = "autoupgrade-reboot.service";
      };
    };
  };
}
