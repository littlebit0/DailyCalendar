# Sourced by the macOS "Flutter Assemble" build phase, before macos_assemble.sh.
# Google rejects Desktop OAuth token requests without the client secret, and the
# sandboxed app cannot read the local config file itself. Adding the define here
# covers direct `flutter build macos` and `xcodebuild` runs as well as
# tool/flutter.sh, so a local build never silently loses Google login.
_daily_has_secret=false
for _daily_define in $(printf '%s' "${DART_DEFINES:-}" | tr ',' ' '); do
  case "$(printf '%s' "$_daily_define" | /usr/bin/base64 -D 2>/dev/null)" in
    GOOGLE_DESKTOP_CLIENT_SECRET=?*) _daily_has_secret=true ;;
  esac
done

if [ "$_daily_has_secret" = false ]; then
  _daily_secret="${GOOGLE_DESKTOP_CLIENT_SECRET:-}"
  _daily_config="${GOOGLE_DESKTOP_OAUTH_CONFIG:-$HOME/Library/Application Support/Daily/google_desktop_oauth.json}"
  for _daily_key in installed.client_secret client_secret; do
    if [ -z "$_daily_secret" ] && [ -f "$_daily_config" ]; then
      _daily_secret="$(/usr/bin/plutil -extract "$_daily_key" raw -o - "$_daily_config" 2>/dev/null)" || _daily_secret=""
    fi
  done
  if [ -n "$_daily_secret" ]; then
    _daily_define="$(printf 'GOOGLE_DESKTOP_CLIENT_SECRET=%s' "$_daily_secret" | /usr/bin/base64 | tr -d '\n')"
    export DART_DEFINES="${DART_DEFINES:+$DART_DEFINES,}$_daily_define"
  else
    echo "warning: GOOGLE_DESKTOP_CLIENT_SECRET is missing; Google login will fail in this macOS build."
  fi
fi
unset _daily_has_secret _daily_secret _daily_config _daily_key _daily_define
