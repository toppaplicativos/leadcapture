#!/bin/sh
set -eu
# Xcode calls this before Flutter builds a Release runner.
[ "${CONFIGURATION:-}" = "Release" ] || exit 0
die() { printf 'LeadCapture release: %s\n' "$1" >&2; exit 1; }
[ "${LC_STORE_RELEASE:-}" = YES ] || die 'Store release is not enabled; use Debug for local QA.'
[ -n "${LC_IOS_BUNDLE_ID:-}" ] || die 'Set the permanent bundle ID verified in App Store Connect.'
printf '%s' "$LC_IOS_BUNDLE_ID" | grep -Eq '^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z][A-Za-z0-9-]*)+$' || die 'Invalid bundle ID.'
case "$LC_IOS_BUNDLE_ID" in online.leadcapture.leadcaptureFlutter|*.debug|*.test|*.beta) die 'Do not ship a placeholder or test bundle ID.';; esac
[ "${PRODUCT_BUNDLE_IDENTIFIER:-}" = "$LC_IOS_BUNDLE_ID" ] || die 'Bundle ID does not match the release configuration.'
printf '%s' "${LC_IOS_TEAM_ID:-}" | grep -Eq '^[A-Z0-9]{10}$' || die 'Set the verified Apple team ID.'
[ "${DEVELOPMENT_TEAM:-}" = "$LC_IOS_TEAM_ID" ] || die 'Signing team does not match release configuration.'
[ "${CODE_SIGNING_ALLOWED:-NO}" = YES ] || die 'Store release must be signed.'
case "${SDK_NAME:-}" in iphoneos*) ;; *) die 'Store release requires the iPhoneOS SDK.';; esac
sdk_version=${SDK_VERSION:-}
sdk_major=${sdk_version%%.*}
case "$sdk_major" in ''|*[!0-9]*) die 'Unable to determine the iOS SDK version.';; esac
[ "$sdk_major" -ge 26 ] || die 'iOS SDK 26 or newer required.'
xcode_major=${XCODE_VERSION_MAJOR:-}
case "$xcode_major" in ''|*[!0-9]*) die 'Unable to determine Xcode version.';; esac
[ "$xcode_major" -ge 2600 ] || die 'Xcode 26 or newer required.'
# Flutter forwards Dart defines as comma-separated base64 name=value fields.
# Do not echo their values or include them in diagnostic output.
set -f
old_ifs=$IFS; IFS=,
seen_origin=0; seen_login=0; seen_url=0; seen_qa=0
for encoded in ${DART_DEFINES:-}; do
  decoded=$(printf '%s' "$encoded" | /usr/bin/openssl base64 -d -A 2>/dev/null) || die 'Malformed Dart build defines.'
  case "$decoded" in
    LEADCAPTURE_API_ORIGIN=*) [ "$seen_origin" = 0 ] || die 'Duplicate API origin.'; seen_origin=1
      case "$decoded" in LEADCAPTURE_API_ORIGIN=https://app.leadcapture.online|LEADCAPTURE_API_ORIGIN=https://app.leadcapture.online/) ;; *) die 'Store release must use production API.';; esac ;;
    LEADCAPTURE_LOCAL_QA=*) [ "$seen_qa" = 0 ] || die 'Duplicate local QA option.'; seen_qa=1
      case "$decoded" in LEADCAPTURE_LOCAL_QA=false|LEADCAPTURE_LOCAL_QA=) ;; *) die 'Local QA may not ship.';; esac ;;
    RADAR_PILOT_LOGIN=*) [ "$seen_login" = 0 ] || die 'Duplicate pilot option.'; seen_login=1
      case "$decoded" in RADAR_PILOT_LOGIN=false|RADAR_PILOT_LOGIN=) ;; *) die 'QA Radar login may not ship.';; esac ;;
    RADAR_PILOT_URL=*) [ "$seen_url" = 0 ] || die 'Duplicate pilot URL.'; seen_url=1
      [ "$decoded" = RADAR_PILOT_URL= ] || die 'QA Radar URL may not ship.' ;;
    *=*) ;;
    *) die 'Invalid Dart build define.' ;;
  esac
done
IFS=$old_ifs
exit 0
