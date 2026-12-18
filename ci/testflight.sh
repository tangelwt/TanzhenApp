#!/usr/bin/env bash
set -euo pipefail

required=(
  TANZHEN_API_ENVIRONMENT IOS_DISTRIBUTION_P12_BASE64 IOS_DISTRIBUTION_P12_PASSWORD
  IOS_PROVISIONING_PROFILE_BASE64 ASC_KEY_P8 ASC_KEY_ID ASC_ISSUER_ID
)
for name in "${required[@]}"; do
  if [[ -z "${!name:-}" ]]; then
    echo "::error::Missing $name on the Tanzhen repository."
    exit 1
  fi
done

case "$TANZHEN_API_ENVIRONMENT" in
  production) api_origin='https://aipeini.cn' ;;
  beta) api_origin='https://aipeini.cn/tanzhen-beta' ;;
  *) echo '::error::Select the production or beta environment.'; exit 1 ;;
esac

build_audience="${TANZHEN_BUILD_AUDIENCE:-INTERNAL_ONLY}"
case "$build_audience" in
  INTERNAL_ONLY) internal_testing_only=true ;;
  APP_STORE_ELIGIBLE)
    if [[ "$TANZHEN_API_ENVIRONMENT" != production ]]; then
      echo '::error::An App Store-eligible build requires the production API.'
      exit 1
    fi
    internal_testing_only=false
    ;;
  *) echo '::error::Select a valid App Store Connect build audience.'; exit 1 ;;
esac
printf 'App Store Connect build audience: %s\n' "$build_audience"
printf 'TestFlight backend: %s (%s)\n' "$TANZHEN_API_ENVIRONMENT" "$api_origin"
curl --fail --silent --show-error --max-time 20 "$api_origin/api/guest/meet" |
  python3 -c 'import json, sys; assert isinstance(json.load(sys.stdin)["posts"], list)'

build="${BUILD_NUMBER:-$((100 + GITHUB_RUN_NUMBER))}"
if [[ ! "$build" =~ ^[1-9][0-9]{0,3}$ ]]; then
  echo '::error::Set a unique build number from 1 to 9999.'
  exit 1
fi

bundle_id='com.aipeini.tanzhen'
expected_team='T4674U9VK2'
umask 077
signing_dir="$(mktemp -d "$RUNNER_TEMP/tanzhen-signing.XXXXXXXX")"
keychain="$signing_dir/signing.keychain-db"
keychain_password="$(openssl rand -hex 24)"
installed_profile=''
cleanup() {
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  if [[ -n "$installed_profile" ]]; then rm -f -- "$installed_profile"; fi
  rm -f -- "$signing_dir"/{distribution.p12,app.mobileprovision,profile.plist,AuthKey.p8,ExportOptions.plist}
  rmdir "$signing_dir" 2>/dev/null || true
}
trap cleanup EXIT

printf '%s' "$ASC_KEY_P8" > "$signing_dir/AuthKey.p8"
printf '%s' "$IOS_DISTRIBUTION_P12_BASE64" | base64 -D > "$signing_dir/distribution.p12"
printf '%s' "$IOS_PROVISIONING_PROFILE_BASE64" | base64 -D > "$signing_dir/app.mobileprovision"
security cms -D -i "$signing_dir/app.mobileprovision" -o "$signing_dir/profile.plist"

plist_read() { /usr/libexec/PlistBuddy -c "Print :$1" "$signing_dir/profile.plist"; }
uuid="$(plist_read UUID)"
profile_name="$(plist_read Name)"
if [[ "$(plist_read TeamIdentifier:0)" != "$expected_team" ||
      "$(plist_read Entitlements:application-identifier)" != "$expected_team.$bundle_id" ||
      "$(plist_read Entitlements:get-task-allow)" != false ]] ||
   plist_read ProvisionedDevices >/dev/null 2>&1 ||
   [[ "$(plist_read ProvisionsAllDevices 2>/dev/null || true)" == true ]]; then
  echo "::error::An App Store distribution profile for $bundle_id is required."
  exit 1
fi

if [[ "$(plist_read Entitlements:aps-environment 2>/dev/null || true)" != production ]]; then
  echo '::error::This TestFlight build requires a distribution profile with production push notifications.'
  exit 1
fi

profile_dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profile_dir"
installed_profile="$profile_dir/$uuid.mobileprovision"
cp "$signing_dir/app.mobileprovision" "$installed_profile"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$signing_dir/distribution.p12" -P "$IOS_DISTRIBUTION_P12_PASSWORD" \
  -T /usr/bin/codesign -t cert -f pkcs12 -k "$keychain"
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain"
unset ASC_KEY_P8 IOS_DISTRIBUTION_P12_BASE64 IOS_DISTRIBUTION_P12_PASSWORD IOS_PROVISIONING_PROFILE_BASE64

archive="$RUNNER_TEMP/Tanzhen.xcarchive"
xcodebuild archive -project Tanzhen.xcodeproj -scheme Tanzhen -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" \
  CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=Apple Distribution" \
  "DEVELOPMENT_TEAM=$expected_team" "PROVISIONING_PROFILE_SPECIFIER=$profile_name" \
  "CURRENT_PROJECT_VERSION=$build" "TANZHEN_API_ORIGIN=$api_origin"

app_info="$archive/Products/Applications/探真.app/Info.plist"
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :TanzhenAPIOrigin' "$app_info")" != "$api_origin" ||
      "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_info")" != "$bundle_id" ||
      "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app_info")" != "$build" ]]; then
  echo '::error::The signed archive has an unexpected API origin, Bundle ID, or build number.'
  exit 1
fi
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_info")"

cat > "$signing_dir/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>testFlightInternalTestingOnly</key><$internal_testing_only/>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>teamID</key><string>$expected_team</string>
  <key>provisioningProfiles</key><dict><key>$bundle_id</key><string>$uuid</string></dict>
</dict></plist>
EOF

xcodebuild -exportArchive -archivePath "$archive" -exportPath "$RUNNER_TEMP/TanzhenExport" \
  -exportOptionsPlist "$signing_dir/ExportOptions.plist" -allowProvisioningUpdates \
  -authenticationKeyPath "$signing_dir/AuthKey.p8" \
  -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
printf 'Uploaded %s build %s for %s to App Store Connect.\n' "$build_audience" "$build" "$bundle_id"
printf 'build_number=%s\n' "$build" >> "$GITHUB_OUTPUT"
printf '## TestFlight %s (%s)\n\nBackend: **%s** (%s)\n\nBuild audience: **%s**\n' \
  "$version" "$build" "$TANZHEN_API_ENVIRONMENT" "$api_origin" "$build_audience" >> "$GITHUB_STEP_SUMMARY"
