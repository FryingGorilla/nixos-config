# Compiles the engine. Runs in the container, in the engine's folder.
cmake -B build -DCMAKE_BUILD_TYPE=Release -DGGML_HIP=ON -DGGML_HIP_NO_VMM=ON -DAMDGPU_TARGETS=gfx1030 \
  -DCMAKE_C_COMPILER=/opt/rocm/bin/amdclang -DCMAKE_CXX_COMPILER=/opt/rocm/bin/amdclang++ \
  -DCMAKE_HIP_COMPILER=/opt/rocm/lib/llvm/bin/clang++
cmake --build build --parallel 8 --target llama-server
# Avalon's fixes for ROCm on this generation of cards, applied to copies.
bash scripts/rocr-fix.sh
test -e build/bin/libggml-hip-packets.so
