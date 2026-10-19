class Matibar < Formula
  desc "Fully custom Touch Bar for MacBook Pro"
  homepage "https://github.com/RoccoDeDog/MatiBar"
  url "https://github.com/RoccoDeDog/MatiBar/archive/refs/tags/v1.0.2.tar.gz"
  sha256 "daaace37cc4e45fbdce4d54d7cc9d21ec4a6facd2eebd5f679e29da449b4bacf"
  license "MIT"

  livecheck do
    url :stable
    strategy :github_latest
  end

  # Built with clang from the Xcode Command Line Tools, which Homebrew already requires.
  depends_on macos: :monterey

  def install
    system "sh", "build.sh"
    prefix.install "MatiBar.app"

    # What `brew services` runs. It plays the role of install.sh's LaunchAgent:
    # - opens MatiBar through LaunchServices, so macOS asks for Location / Automation /
    #   Audio permissions as "MatiBar" and not as "sh";
    # - keeps the blackout guard agent registered while the service runs;
    # - gives Apple's Control Strip back on `brew services stop`, and on `brew uninstall`
    #   (it notices the app is gone and removes its own LaunchAgent).
    (libexec/"matibar-service").write <<~SH
      #!/bin/sh
      APP="#{opt_prefix}/MatiBar.app"
      BIN="$APP/Contents/MacOS/MatiBar"
      DOMAIN="gui/$(id -u)"
      AGENTS="$HOME/Library/LaunchAgents"
      SELF_LABEL="#{plist_name}"
      GLABEL="com.mati.matibar.guard"
      GPLIST="$AGENTS/$GLABEL.plist"
      MARKER="$HOME/Library/Application Support/MatiBar/blackout.json"

      log() { echo "$(date '+%Y-%m-%d %H:%M:%S') matibar-service: $*"; }
      app_pids() { pgrep -f '/matibar/(.*/)?MatiBar[.]app/Contents/MacOS/MatiBar$'; }

      install_guard() {
        mkdir -p "$AGENTS" "$(dirname "$MARKER")"
        cat > "$GPLIST" <<EOF
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key><string>$GLABEL</string>
        <key>ProgramArguments</key>
        <array><string>$BIN</string><string>--guard</string></array>
        <key>KeepAlive</key>
        <dict><key>PathState</key><dict><key>$MARKER</key><true/></dict></dict>
        <key>ThrottleInterval</key><integer>2</integer>
      </dict>
      </plist>
      EOF
        launchctl bootout "$DOMAIN/$GLABEL" 2>/dev/null
        launchctl bootstrap "$DOMAIN" "$GPLIST" || log "could not load the blackout guard"
      }

      remove_guard() {
        launchctl bootout "$DOMAIN/$GLABEL" 2>/dev/null
        rm -f "$GPLIST"
      }

      stop_app() {
        pids=$(app_pids)
        [ -n "$pids" ] || return 0
        kill $pids 2>/dev/null
        for _ in 1 2 3 4 5 6 7 8 9 10; do
          [ -n "$(app_pids)" ] || return 0
          sleep 0.5
        done
        kill -9 $(app_pids) 2>/dev/null
      }

      restore_strip() {
        defaults write com.apple.touchbar.agent PresentationModeGlobal -string appWithControlStrip
        killall ControlStrip 2>/dev/null
      }

      on_stop() {
        trap '' TERM INT HUP
        log "stopping"
        stop_app
        # A blackout was active: give the screen and keyboard back (same as uninstall.sh).
        if [ -f "$MARKER" ] && [ -x "$BIN" ]; then "$BIN" --guard; fi
        remove_guard
        restore_strip
        exit 0
      }

      on_uninstalled() {
        trap '' TERM INT HUP
        log "MatiBar was uninstalled, restoring the normal Touch Bar"
        stop_app
        remove_guard
        restore_strip
        rm -f "$AGENTS/$SELF_LABEL.plist"
        trap - TERM
        launchctl bootout "$DOMAIN/$SELF_LABEL"
        exit 0
      }

      trap on_stop TERM INT HUP

      if [ -f "$AGENTS/com.mati.matibar.plist" ]; then
        log "warning: an install.sh copy of MatiBar is also set to run; remove it with its ./uninstall.sh"
      fi
      [ -x "$BIN" ] || { log "$BIN not found"; exit 1; }

      install_guard
      if [ -z "$(app_pids)" ]; then
        open -n -g -a "$APP" || { log "could not open $APP"; exit 1; }
      fi
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        [ -n "$(app_pids)" ] && break
        sleep 1
      done
      REAL=$(cd "$APP" && pwd -P)
      log "running $REAL"

      missing=0
      while :; do
        sleep 3 & wait $!
        if [ -d "$APP" ]; then
          missing=0
          # `brew upgrade` removed the version that is running: restart on the new one.
          if [ ! -d "$REAL" ]; then log "upgraded, restarting"; stop_app; exit 1; fi
        else
          missing=$((missing + 1))
          [ "$missing" -ge 2 ] && on_uninstalled
        fi
        [ -n "$(app_pids)" ] || { log "MatiBar exited, restarting"; exit 1; }
      done
    SH
    chmod 0755, libexec/"matibar-service"
  end

  service do
    run opt_libexec/"matibar-service"
    keep_alive successful_exit: false
    process_type :interactive
    log_path var/"log/matibar.log"
    error_log_path var/"log/matibar.log"
  end

  def caveats
    <<~EOS
      MatiBar needs a MacBook Pro with a Touch Bar.

      Start it now and at every login (full-width Touch Bar):
        brew services start matibar
      Stop it and get Apple's normal Touch Bar back:
        brew services stop matibar
      `brew uninstall matibar` also gives the normal Touch Bar back.

      If you installed MatiBar before with ./install.sh, run its ./uninstall.sh first.
      The first time you use weather and audio controls, macOS asks for Location and
      Automation (Spotify / Music) permission: approve them.
    EOS
  end

  test do
    bin_path = prefix/"MatiBar.app/Contents/MacOS/MatiBar"
    assert_predicate bin_path, :executable?
    system "codesign", "--verify", prefix/"MatiBar.app"
    # Without an active blackout the guard has nothing to restore and exits at once.
    system bin_path, "--guard"
  end
end
