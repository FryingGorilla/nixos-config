{ inputs, self, ... }:

{
  flake.nixosModules.pc = { lib, pkgs, ... }: {
    imports = [ inputs.trove.nixosModules.agent ];

    # Lets Trove on the phone use this PC's llama.cpp, over Tailscale only.
    # karl's user services then start at boot, llama.cpp among them, so Trove can
    # use the models on a PC that it has just switched on, before anyone logs in.
    services.trove-agent = {
      enable = true;
      user = "karl";
      upstream = "http://127.0.0.1:10532";
    };
    # ~/.config is not kept, so Home Manager makes those services anew at each boot.
    # Starting them before it has done so would miss them.
    systemd.services.linger-users.after = [ "home-manager-karl.service" ];

    hardware.graphics = {
      enable = true;
      enable32Bit = true;
    };

    # Use Mesa's AMDGPU driver and expose the ROCm OpenCL/HIP runtime.
    hardware.amdgpu.opencl.enable = true;
    nixpkgs.config.rocmSupport = true;

    # The Logitech receiver can signal wake even with its mouse switched off.
    # Match its USB IDs so this follows the receiver when changing ports.
    services.udev.extraRules = ''
      ACTION=="add|bind|change", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="046d", ATTR{idProduct}=="c547", TEST=="power/wakeup", ATTR{power/wakeup}="disabled"
      # Lets heimdall flash a Samsung phone in download mode without root.
      SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="04e8", ATTR{idProduct}=="685d", MODE="0660", GROUP="wheel"
    '';

    # Wake on a magic packet (64). NetworkManager sets up the port, so tell it:
    # networking.interfaces.<name>.wakeOnLan matches the port's name too early at boot.
    networking.networkmanager.settings.connection."ethernet.wake-on-lan" = 64;

    # Accept SSH keys over Tailscale only.
    services.openssh = {
      enable = true;
      openFirewall = false;
      settings = {
        PubkeyAuthentication = true;
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    };
    networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 22 ];

    # Reapply immediately before sleep in case a driver enabled wake after udev.
    powerManagement.powerDownCommands = ''
      for device in /sys/bus/usb/devices/*; do
        [ -r "$device/idVendor" ] && [ -r "$device/idProduct" ] || continue
        if [ "$(cat "$device/idVendor")" = 046d ] &&
           [ "$(cat "$device/idProduct")" = c547 ] &&
           [ -w "$device/power/wakeup" ]; then
          echo disabled > "$device/power/wakeup"
        fi
      done
    '';

    # Super+F5 brings back a monitor that stays black. With the monitor off, the
    # graphics card powers down and does not notice it being switched on again.
    # Triggerhappy reads the keyboard itself, so the key also works at the login
    # screen, where niri is not running.
    services.triggerhappy = {
      enable = true;
      # Opening the keyboards and starting the service below both need root.
      user = "root";
      bindings = [
        {
          keys = [ "F5" "LEFTMETA" ];
          cmd = "${pkgs.systemd}/bin/systemctl start --no-block wake-monitor.service";
        }
      ];
    };
    # Everyone may write to it by default. Only udev, as root, needs to.
    systemd.sockets.triggerhappy.socketConfig.SocketMode = "0600";

    systemd.services.wake-monitor = {
      description = "Make the graphics card look for the monitor again";
      serviceConfig.Type = "oneshot";
      script = ''
        shopt -s nullglob

        connected() { grep -qx connected /sys/class/drm/card*-*/status; }

        # 0 acts as if the cables were pulled out, 1 looks for monitors.
        hotplug() {
          for port in /sys/class/drm/card[0-9]-*; do
            name="''${port##*/}"
            file="/sys/kernel/debug/dri/''${name:4:1}/''${name#*-}/trigger_hotplug"
            if [ -e "$file" ]; then echo "$1" > "$file" || true; fi
          done
        }

        power() {
          for file in /sys/class/drm/card[0-9]/device/power/control; do
            echo "$1" > "$file"
          done
        }

        if connected; then was_connected=1; else was_connected=; fi

        # The card checks its ports as it wakes. It must then stay awake until the
        # monitor has answered, which can take some seconds after switching it on.
        trap 'power auto' EXIT
        power on

        if [ "$was_connected" ]; then
          echo "Monitor is connected, restarting its signal"
          hotplug 0
          sleep 1
          hotplug 1
        fi

        for second in {1..20}; do
          if connected; then
            echo "Monitor found"
            exit 0
          fi
          sleep 1
          if (( second % 5 == 0 )); then hotplug 1; fi
        done
        echo "No monitor answered"
      '';
    };

    # Boot menu entry for the Avalon engine, which runs models larger than VRAM.
    # The normal entry stays the default and has none of these settings.
    specialisation.ai.configuration = {
      system.nixos.tags = [ "ai" ];
      # nemochonk: the engine and its model.
      environment.systemPackages = [ (pkgs.callPackage ../../../packages/avalon { }) ];
      # The default mask without GFXOFF (0x8000): copies to the GPU can hang
      # after it was idle.
      boot.kernelParams = [ "amdgpu.ppfeaturemask=0xfff73fff" ];
      # Avoids GPU pauses of 0.5-2.5 s when RAM is nearly full.
      boot.kernel.sysctl = {
        "vm.compaction_proactiveness" = 0;
        "vm.watermark_boost_factor" = 0;
        "vm.watermark_scale_factor" = 30;
        "vm.compact_unevictable_allowed" = 0;
      };
      # The engine locks its experts in RAM. Rootless Docker cannot raise the
      # limit for a container above its own.
      security.pam.loginLimits = [
        { domain = "karl"; type = "-"; item = "memlock"; value = "unlimited"; }
      ];
      systemd.user.services.docker.serviceConfig.LimitMEMLOCK = "infinity";
      # The PC would sleep with the graphics card and nearly all RAM in use, and
      # a server killed by force can hang the graphics driver. Sleep waits for this.
      systemd.services.nemochonk-sleep = {
        description = "Stop NemoChonk before sleep";
        before = [ "sleep.target" ];
        wantedBy = [ "sleep.target" ];
        serviceConfig.Type = "oneshot";
        script = ''
          if systemctl --user --machine=karl@.host --quiet is-active nemochonk; then
            systemctl --user --machine=karl@.host stop nemochonk
          fi
        '';
      };

      # Leaves the memory to NemoChonk. ?? then loads a model that still fits.
      home-manager.users.karl.systemd.user.services.llama-preload.Install.WantedBy = lib.mkForce [ ];
    };

    environment.systemPackages = with pkgs; [
      clinfo
      rocmPackages.rocminfo
      # pi-box and sec: agents in a sandbox and in a virtual machine.
      (callPackage ../../../packages/agent-sandbox {
        secVm = self.nixosConfigurations.sec;
        ask = callPackage ../../../packages/ask { localUrl = "http://127.0.0.1:10532"; };
      })
    ];
  };
}
