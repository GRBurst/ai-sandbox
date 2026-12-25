# The origins of nono's built-in credential services, by name, for rule V16
# (profile-validate.nix). They belong to nono 0.84.0, which embeds them in its binary; the
# check `nono-services` compares them with the pinned nono. A `customCredentials` entry of
# the same name takes the place of the service in nono.
{
  anthropic = "https://api.anthropic.com";
  gemini = "https://generativelanguage.googleapis.com";
  github = "https://api.github.com";
  gitlab = "https://gitlab.com";
  google-ai = "https://generativelanguage.googleapis.com";
  openai = "https://api.openai.com";
}
