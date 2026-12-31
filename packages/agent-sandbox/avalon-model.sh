# avalon-model: prints Pi's name for NemoChonk, or fails if it is not running. Pi has
# to know whether a model takes pictures, and that depends on how it was started.
curl -sf -m 1 http://127.0.0.1:8090/props |
  jq -er '"avalon/nemochonk" + if .modalities.vision then "-images" else "" end'
