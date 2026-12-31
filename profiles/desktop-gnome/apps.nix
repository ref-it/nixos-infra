{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.desktop-gnome;
in
{
  config = lib.mkIf cfg.enable {
    programs.firefox = {
      enable = true;
      # Enterprise policies (about:policies). Firefox fetches the extension
      # from addons.mozilla.org and keeps it updated; users can't remove it.
      policies.ExtensionSettings."uBlock0@raymondhill.net" = {
        install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
        installation_mode = "force_installed";
        private_browsing = true;
      };
      policies.ExtensionSettings."keepassxc-browser@keepassxc.org" = {
        install_url = "https://addons.mozilla.org/firefox/downloads/latest/keepassxc-browser/latest.xpi";
        installation_mode = "force_installed";
      };
      nativeMessagingHosts.packages = [ pkgs.keepassxc ];
      policies.Homepage = {
        URL = "https://hub.stura-ilmenau.de/p/1";
        StartPage = "homepage";
      };
      policies.Preferences = {
        "browser.tabs.closeWindowWithLastTab" = {
          Value = false;
          Status = "default";
        };
        "browser.contentblocking.category" = {
          Value = "strict";
          Status = "default";
        };
      };
      # Passwords belong in KeePassXC
      policies.PasswordManagerEnabled = false;
      policies.OfferToSaveLogins = false;
      policies.HttpsOnlyMode = "force_enabled";
      policies.DisableTelemetry = true;
      policies.DisableFirefoxStudies = true;
    };
    environment.systemPackages = with pkgs; [
      audacity
      element-desktop
      filezilla
      gimp
      gnome-frog
      hunspellDicts.de_DE
      hunspellDicts.en_GB-ise
      hunspellDicts.en_US
      hyphenDicts.de_DE
      hyphenDicts.en_US
      inkscape
      jabref
      kdePackages.kdenlive
      keepassxc
      krita
      libreoffice
      obs-studio
      pdfarranger
      scribus
      shortwave
      signal-desktop
      telegram-desktop
      texliveFull
      texstudio
      thunderbird
      typesetter
      typst
      vlc
      (vscode-with-extensions.override {
        vscodeExtensions = with vscode-extensions; [
          hediet.vscode-drawio
          james-yu.latex-workshop
          mechatroner.rainbow-csv
          ms-ceintl.vscode-language-pack-de
          myriad-dreamin.tinymist
          yzhang.markdown-all-in-one
        ];
      })
      xournalpp
    ]
    # Not on guest-only PCs: everything a guest syncs is gone at logout.
    ++ lib.optional (cfg.localUsers != { }) nextcloud-client;
  };
}
