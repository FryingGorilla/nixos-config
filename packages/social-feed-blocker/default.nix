{ runCommand, zip }:

runCommand "social-feed-blocker.xpi" { nativeBuildInputs = [ zip ]; } ''
  cd ${./extension}
  zip -q -X "$out" ./*
''
