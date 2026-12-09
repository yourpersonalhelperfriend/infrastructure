/**
  This module provides Git, manages my .gitconfig, and installs LFS.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{
  # git is provided by programs, not environment.systemPackages
  programs.git = {

    # enable git and lfs!
    enable = true;
    lfs.enable = true;

    # this maps to .gitconfig
    config = {

      # identity
      user.name = "Thomas Ricci";
      user.email = "me@thomasricci.dev";

      # make git woke
      init.defaultBranch = "main";

      # there are three values for this: true, "input", and false
      # 1. true will convert all line endings to CRLF on checkout
      # 2. "input" will convert all CRLF line endings to LF on commit
      # 3. false will do nothing
      # see https://git-scm.com/book/ms/v2/Customizing-Git-Git-Configuration#:~:text=with%20these%20issues.-,core.autocrlf,-If%20you%E2%80%99re%20programming
      core.autocrlf = "input";

      # gh: prefix
      url."git@github.com:".insteadOf = "gh:";

      # required to be able to commit this config from anyone
      safe.directory = "/config";

      # pull with rebase rebases your local shit on top of origin so you have fewer merge commits
      pull.rebase = true;

      alias = {
        # refresh reloads the git staging area to remove any newly-ignored files.
        refresh = "!git rm -r --cached . && git add .";
        unstash = "stash apply";
      };

      # sign commits with my ssh key
      # this will only work with agent forwarding because private keys are never stored/managed locally
      # see the git module in my desktop config if you want to add local private key management
      user.signingkey = config.tr.pubkey;
      gpg.ssh.allowedSignersFile = pkgs.writeText "gpg.ssh.allowedSignersFile" ''
        me@thomasricci.dev namespaces="git" ${config.tr.pubkey}
      '';
      gpg.format = "ssh";
      commit.gpgsign = true;

      # continue the shadcnification of everything by add trending reactionary git features like git rerere.
      # That's so *agentic*. Isn't it?
      rerere.enabled = true;
    };
  };
}
