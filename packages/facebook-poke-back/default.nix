{ stdenvNoCC, zip }:

stdenvNoCC.mkDerivation {
  pname = "facebook-poke-back";
  version = "1.2.0";

  src = ./extension;

  nativeBuildInputs = [ zip ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/share/mozilla/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}"
    zip -q -X -r \
      "$out/share/mozilla/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}/facebook-poke-back@local.xpi" \
      ./*
    runHook postInstall
  '';

  passthru.addonId = "facebook-poke-back@local";

  meta = {
    description = "Returns incoming Facebook pokes using an inactive tab, opened only when needed";
    mozPermissions = [
      "alarms"
      "scripting"
      "storage"
      "https://www.facebook.com/*"
    ];
  };
}
