# The local models for ??, for Pi and for the editor, best first. ask-models picks
# the first one that fits into the memory that is free, and downloads the ones that
# this machine can run at all.
#
# vram and ram are what a model needs in MiB, with its context. ask and code say
# what it is good enough for. limit is how many characters of piped text ?? passes
# on, which keeps the time to an answer short. options and append (messages) go into
# each request of ??, to answer without thinking. If that answer was unusable, it
# thinks for up to retry.max_tokens before the next one. preset holds options of
# llama-server.
#
# All are uncensored versions, as the originals also refuse harmless requests
# about security. Measured in December 2026 on the RX 6800 with 36 requests to ??,
# right answers and median time (before, Gemma 4 26B: 27, 0.5 s):
#   glimmer    30  0.9 s   35 tokens/s, reads 320/s; solved all 8 coding tasks
#   gemma      20  0.3 s   on the CPU of the PC 1.5 s
#   minicpm    15  0.6 s   128 tokens/s, reads 2000/s; 7 of 8 coding tasks. On the
#                          CPU of the PC 15 tokens/s, reads 64/s
# LFM3 1.7B, MiniCPM5 2B and Gemma 4 E2B got 11 or fewer.
let
  hf = repo: commit: file: "https://huggingface.co/${repo}/resolve/${commit}/${file}";
  # Nothing is left for fit to decide, and deciding takes 0.2 s of each load.
  gpu = { n-gpu-layers = 99; threads = 6; fit = "off"; };
  cpu = {
    device = "none";
    n-gpu-layers = 0;
    # Linux can drop the parts of the file that are not in use.
    load-mode = "mmap";
  };

  minicpm = {
    ask = false;
    code = true;
    files = [ {
      file = "minicpm5-15b-abliterated-q4_k_m.gguf";
      sha256 = "ed8531e282866e533d15c3b76085d3321f06cfe9f3e45fb288a2fa95b78a0a0b";
      url = hf "SC117/MiniCPM5-15B-A2.5B-abliterated-FIT-GGUF" "be71f6fefbc29cdd47815b44ee98620ccede7cc9" "MiniCPM5-15B-A2.5B-abliterated-FIT-Q4_K_M.gguf";
    } ];
    preset = { temp = 1; top-p = 0.95; min-p = 0; };
    pi.compat.thinkingFormat = "qwen-chat-template"; # thinking is on or off
  };

  gemma = {
    ask = true;
    code = false;
    files = [ {
      file = "gemma-4-e4b-abliterated-q4_k.gguf";
      sha256 = "64434f2da081f912729e5c4732def7303eb5244d3fee493b9675bc4e9af52d4c";
      url = hf "huihui-ai/Huihui-gemma-4-E4B-it-qat-q4_0-unquantized-abliterated-GGUF" "bc37dec4db35ea0fcad97be7a8c6b3f6a499616b" "Huihui-gemma-4-E4B-it-qat-q4_0-unquantized-abliterated-Q4_K.gguf";
    } ];
    options.chat_template_kwargs.enable_thinking = false;
    retry = { chat_template_kwargs.enable_thinking = false; temperature = 0.8; };
    preset = { };
  };
in
[
  # Its drafters would write 17% faster at best, for 2.6 GB of VRAM.
  {
    name = "glimmer";
    ask = true;
    code = true;
    vram = 11200;
    ram = 1500;
    files = [ {
      file = "glimmer-1.5-30b-uncensored-iq3_xxs.gguf";
      sha256 = "ea4ebcef8c4090f1680733495f98aff51dd2eb3728f2d6b9b34c7a1b1d3e81d9";
      url = hf "AtomicChat/Muse-Glimmer-1.5-30B-Uncensored-GGUF" "e7a89419e5ef0e888720dd2eca9c7e76fdbfb9a2" "Muse-Glimmer-1.5-30B-Uncensored-IQ3_XXS.gguf";
    } ];
    limit = 24000;
    context = 65536;
    # It cannot be told not to think, so its thinking is already written: 0.9 s
    # instead of 4 s for an answer.
    options = { continue_final_message = "content"; add_generation_prompt = false; };
    append = [ {
      role = "assistant";
      reasoning_content = "I will reply with the exact command that does all of this when run here, creating folders that do not exist and installing nothing that is available.";
      content = "";
    } ];
    retry = { reasoning_effort = "low"; max_tokens = 150; };
    # A ubatch of 1024 reads 10% faster, for 250 MiB of the card's memory.
    preset = gpu // { temp = 1; top-p = 0.95; top-k = 64; ubatch-size = 1024; };
    pi = {
      # Its template has no way to turn thinking off.
      thinkingLevelMap = { off = null; minimal = null; low = "low"; medium = "medium"; high = "high"; xhigh = "xhigh"; };
      compat = { supportsReasoningEffort = true; thinkingFormat = "openai"; };
    };
  }
  (minicpm // { name = "minicpm"; vram = 10000; ram = 1500; context = 65536; preset = gpu // minicpm.preset; })
  (gemma // { name = "gemma"; vram = 3700; ram = 1500; limit = 24000; context = 32768; preset = gpu; })
  (minicpm // { name = "minicpm-cpu"; vram = 0; ram = 10500; context = 32768; preset = cpu // minicpm.preset; })
  (gemma // { name = "gemma-cpu"; vram = 0; ram = 4000; limit = 6000; context = 16384; preset = cpu; })
]
