{ lib, appimageTools, fetchurl, withSystemVencord ? false }:

assert lib.assertMsg (!withSystemVencord)
  "The official Vesktop AppImage manages its own Vencord installation.";

let
  pname = "vesktop";
  version = "1.7.2";
  src = fetchurl {
    url = "https://github.com/Vencord/Vesktop/releases/download/v${version}/Vesktop-${version}.AppImage";
    hash = "sha256-elu+Em6FjDJfTyQ1ZxTbGpjLeSQFBWZas+pFS9j5/0I=";
  };
  contents = appimageTools.extractType2 { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;
  extraPkgs = pkgs: [ pkgs.pipewire pkgs.libpulseaudio ];
  extraInstallCommands = ''
    install -Dm644 ${contents}/vesktop.desktop $out/share/applications/vesktop.desktop
    substituteInPlace $out/share/applications/vesktop.desktop \
      --replace-fail 'Exec=AppRun' 'Exec=vesktop'
    cp -r ${contents}/usr/share/icons $out/share/
  '';
  meta = {
    description = "Official Vesktop release with its matching Electron runtime";
    homepage = "https://vesktop.dev";
    license = lib.licenses.gpl3Only;
    mainProgram = "vesktop";
    platforms = [ "x86_64-linux" ];
  };
}
