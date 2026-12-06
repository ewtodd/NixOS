{
  pkgs,
  lib,
  inputs,
  ...
}:
{
  # mkOrder 1900 puts this after kitty's shell integration (default order
  # 1000), so pillbox's hook runs first in PROMPT_COMMAND and reads the
  # command's real $?. The linux console has no Nerd Font for the pill
  # glyphs, so it keeps the plain system prompt.
  programs.bash.initExtra = lib.mkOrder 1900 ''
    if [[ "$TERM" != "dumb" && "$TERM" != "linux" ]]; then
      eval "$(${
        lib.getExe inputs.pillbox.packages.${pkgs.stdenv.hostPlatform.system}.default
      } init bash)"
    fi
  '';
}
