import Foundation

/// Shell script executed detached after Tendedero quits to swap the staged bundle into place,
/// verify its signature, launch it, confirm the new process stays alive across the observation
/// window, and automatically roll back to the previous bundle if anything fails.
enum UpdateHelperScript {
    static func script() -> String {
        func shSingleQuoted(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let msgRollback0 = shSingleQuoted(L("Previous version restored and relaunched"))
        let msgRollback2 = shSingleQuoted(L("Previous version restored, but could not relaunch; please open Tendedero manually"))
        let msgRollback3 = shSingleQuoted(L("Previous version restored, but launch could not be confirmed; please open Tendedero manually"))
        let msgRollbackOther = shSingleQuoted(L("Could not restore previous version; please reinstall manually from DMG"))
        let msgNotReplaced = shSingleQuoted(L("Tendedero is still running; existing version kept intact"))
        let msgTargetChanged = shSingleQuoted(L("Tendedero.app on disk changed during update; relaunch Tendedero and try again"))
        let msgStagedChanged = shSingleQuoted(L("Staged version changed before installation; existing version kept intact"))
        let msgBackupFailed = shSingleQuoted(L("Could not back up previous version; existing version kept intact"))
        let msgSignatureFailed = shSingleQuoted(L("New version failed signature verification"))
        let msgLaunchFailed = shSingleQuoted(String(format: L("New version failed to launch (status %@)"), "__STATUS__"))
        let msgNotRunning = shSingleQuoted(L("New version process did not appear"))
        let msgCrashed = shSingleQuoted(L("New version exited shortly after launch"))
        let msgInstalled = shSingleQuoted(L("Updated and launched the new version"))
        let msgJoinSep = shSingleQuoted(L("; "))

        return """
        #!/bin/sh
        # 1 target  2 new  3 backup  4 pid  5 launch  6 wait ticks  7 confirm ticks  8 stage dir
        # 9 result file  10 notify script  11 target's executable  12 its stamp
        # 13 staged executable  14 its stamp
        target="$1"; new="$2"; backup="$3"; pid="$4"; launch="$5"
        waitTicks="$6"; confirmTicks="$7"; stage="$8"; result="$9"; notify="${10}"
        targetExec="${11}"; targetStamp="${12}"; newExec="${13}"; newStamp="${14}"

        MSG_ROLLBACK_0=\(msgRollback0)
        MSG_ROLLBACK_2=\(msgRollback2)
        MSG_ROLLBACK_3=\(msgRollback3)
        MSG_ROLLBACK_OTHER=\(msgRollbackOther)
        MSG_NOT_REPLACED=\(msgNotReplaced)
        MSG_TARGET_CHANGED=\(msgTargetChanged)
        MSG_STAGED_CHANGED=\(msgStagedChanged)
        MSG_BACKUP_FAILED=\(msgBackupFailed)
        MSG_SIGNATURE_FAILED=\(msgSignatureFailed)
        MSG_LAUNCH_FAILED_TPL=\(msgLaunchFailed)
        MSG_NOT_RUNNING=\(msgNotRunning)
        MSG_CRASHED=\(msgCrashed)
        MSG_INSTALLED=\(msgInstalled)
        MSG_SEP=\(msgJoinSep)

        cleanup() {
          [ -n "$stage" ] && /bin/rm -rf "$stage"
        }
        trap cleanup EXIT

        finish() {
          outcome="$1"; message="$2"; code="$3"
          # Clean the staging directory first: the result file is the caller's signal that this run
          # is over, so nothing of ours may still be next to the app when it appears.
          cleanup
          trap - EXIT
          [ -n "$result" ] && printf '%s\\n%s\\n' "$outcome" "$message" > "$result" 2>/dev/null
          echo "helper: $outcome - $message"
          if [ "$outcome" != "installed" ]; then
            if [ -n "$notify" ] && [ -x "$notify" ]; then "$notify" "$message" >/dev/null 2>&1; fi
          fi
          exit "$code"
        }

        running() {
          [ -n "$1" ] || return 1
          _r_target="${1%/}"
          [ -n "$_r_target" ] || return 1
          _r_prefix="${_r_target}/Contents/MacOS/"
          _r_real="$(CDPATH="" cd -- "$_r_target" 2>/dev/null && /bin/pwd -P)"
          _r_real_prefix=""
          if [ -n "$_r_real" ]; then
            _r_real_prefix="${_r_real}/Contents/MacOS/"
          fi
          # Query executable paths (`comm`, not `args`) and match literal prefixes so install.sh's
          # own arguments (e.g. $11) or regex metacharacters in bundle paths never false-match.
          /bin/ps -axwwo pid=,comm= | _R_SELF="$$" _R_P1="$_r_prefix" _R_P2="$_r_real_prefix" /usr/bin/awk '
            BEGIN {
              self = ENVIRON["_R_SELF"]
              p1 = ENVIRON["_R_P1"]
              p2 = ENVIRON["_R_P2"]
              found = 0
            }
            {
              line = $0
              sub(/^[[:space:]]+/, "", line)
              if (line !~ /^[0-9]+[[:space:]]+/) next
              pid = line
              sub(/[[:space:]].*$/, "", pid)
              if (pid == self) next
              cmd = line
              sub(/^[0-9]+[[:space:]]+/, "", cmd)
              if ((p1 != "" && index(cmd, p1) == 1) || (p2 != "" && index(cmd, p2) == 1)) {
                found = 1
                exit 0
              }
            }
            END { exit (found ? 0 : 1) }
          '
        }

        restore_old() {
          [ -e "$backup" ] || { echo "helper: no backup to restore"; return 1; }
          /bin/rm -rf "$target" 2>/dev/null
          /bin/mv "$backup" "$target" || { echo "helper: could not move the backup back"; return 1; }
          "$launch" "$target"
          oldLaunchStatus=$?
          echo "helper: old version restored (launch status $oldLaunchStatus)"
          if [ "$oldLaunchStatus" -ne 0 ]; then return 2; fi
          k=0
          while [ "$k" -lt "$confirmTicks" ]; do
            if running "$target"; then return 0; fi
            k=$((k + 1))
            /bin/sleep 0.3
          done
          return 3
        }

        rollback_message() {
          case "$1" in
            0) printf '%s' "$MSG_ROLLBACK_0" ;;
            2) printf '%s' "$MSG_ROLLBACK_2" ;;
            3) printf '%s' "$MSG_ROLLBACK_3" ;;
            *) printf '%s' "$MSG_ROLLBACK_OTHER" ;;
          esac
        }

        echo "helper: target=$target"
        echo "helper: backup=$backup"

        i=0
        while [ "$i" -lt "$waitTicks" ]; do
          /bin/kill -0 "$pid" 2>/dev/null || break
          i=$((i + 1))
          /bin/sleep 0.5
        done
        if /bin/kill -0 "$pid" 2>/dev/null; then
          finish "not-replaced" "$MSG_NOT_REPLACED" 4
        fi

        # Both sides are described from disk again here: the executable and the Info.plist its
        # policy came from. The updater saw them earlier, and this helper then waited for the app
        # to quit, so either can have been replaced or had its policy keys edited since.
        targetNow="$(/usr/bin/stat -f '%d:%i:%z:%m' "$targetExec" 2>/dev/null)|$(/usr/bin/stat -f '%d:%i:%z:%m' "$target/Contents/Info.plist" 2>/dev/null)"
        if [ "$targetNow" != "$targetStamp" ]; then
          finish "target-changed" "$MSG_TARGET_CHANGED" 7
        fi
        newNow="$(/usr/bin/stat -f '%d:%i:%z:%m' "$newExec" 2>/dev/null)|$(/usr/bin/stat -f '%d:%i:%z:%m' "$new/Contents/Info.plist" 2>/dev/null)"
        if [ "$newNow" != "$newStamp" ]; then
          finish "failed" "$MSG_STAGED_CHANGED" 8
        fi

        if [ -e "$target" ]; then
          /bin/mv "$target" "$backup" || finish "failed" "$MSG_BACKUP_FAILED" 2
        fi
        if /bin/mv "$new" "$target" && /usr/bin/codesign --verify --strict "$target"; then
          echo "helper: installed"
        else
          restore_old
          restored=$?
          finish "failed" "${MSG_SIGNATURE_FAILED}${MSG_SEP}$(rollback_message $restored)" 3
        fi

        "$launch" "$target"
        launchStatus=$?
        if [ "$launchStatus" -ne 0 ]; then
          restore_old
          restored=$?
          launchMsg="$(printf '%s' "$MSG_LAUNCH_FAILED_TPL" | /usr/bin/sed "s/__STATUS__/${launchStatus}/g")"
          finish "launch-failed" "${launchMsg}${MSG_SEP}$(rollback_message $restored)" 5
        fi

        j=0
        appeared=0
        while [ "$j" -lt "$confirmTicks" ]; do
          if running "$target"; then appeared=1; break; fi
          j=$((j + 1))
          /bin/sleep 0.3
        done
        if [ "$appeared" -eq 0 ]; then
          restore_old
          restored=$?
          finish "not-running" "${MSG_NOT_RUNNING}${MSG_SEP}$(rollback_message $restored)" 6
        fi

        # Appearing once is not enough: it has to still be there after a short observation window.
        m=0
        while [ "$m" -lt 3 ]; do
          /bin/sleep 0.3
          if ! running "$target"; then
            restore_old
            restored=$?
            finish "crashed" "${MSG_CRASHED}${MSG_SEP}$(rollback_message $restored)" 6
          fi
          m=$((m + 1))
        done

        finish "installed" "$MSG_INSTALLED" 0
        """
    }
}
