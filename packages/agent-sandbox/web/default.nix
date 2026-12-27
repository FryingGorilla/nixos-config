# The command behind web.ts, with what it needs for PDFs and for pages that scripts build.
{ lib, writeShellApplication, python3, poppler-utils, chromium }:

let
  source = lib.fileset.toSource { root = ./.; fileset = lib.fileset.fileFilter (file: file.hasExt "py") ./.; };
in
writeShellApplication {
  name = "web";
  runtimeInputs = [ (python3.withPackages (p: [ p.lxml ])) poppler-utils chromium ];
  text = ''exec python3 ${source}/web.py "$@"'';
}
