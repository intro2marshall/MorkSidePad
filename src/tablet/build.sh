#!/bin/zsh
# Build with the installed Android SDK, without copying signing material into
# the repository. A development identity cannot update a user's release APK.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
if [[ $# != 1 || ("${1:-}" != --development && "${1:-}" != --release && "${1:-}" != --unsigned) ]]; then
  print -u2 "usage: $0 --development | --release | --unsigned"
  exit 2
fi
root="$PWD"; sdk="${MORK_TOOLS:-$root/tools}/touch-sdk"; mode="${1#--}"
if [[ -e "$sdk/bin/android.jar" ]]; then
  export JAVA_HOME="${JAVA_HOME:-$sdk/jdk/Contents/Home}"
  sdk_bin="$sdk/bin"; jar="$sdk_bin/android.jar"; jars="$sdk_bin"
else
  android="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
  sdk_bin="$android/build-tools/${MORK_BUILD_TOOLS:-35.0.1}"
  jar="$android/platforms/android-35/android.jar"; jars="$sdk_bin/lib"
fi
[[ -x "$sdk_bin/aapt2" && -e "$jar" && -e "$jars/apksigner.jar" ]] || { print -u2 "Install Android SDK Platform 35 and Build Tools 35.0.1"; exit 1; }
[[ -z "${JAVA_HOME:-}" ]] || export PATH="$JAVA_HOME/bin:$PATH"
export PATH="$sdk_bin:$PATH"
out="$root/build/android"; mkdir -p "$out"
tmp=$(mktemp -d "$out/work.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/classes" "$tmp/dex" "$tmp/java"
python3 src/Native/descriptor.py --verify
aapt2 compile --dir src/tablet/res -o "$tmp/res.zip"
aapt2 link -I "$jar" --java "$tmp/java" --manifest src/tablet/AndroidManifest.xml -o "$tmp/unsigned.apk" "$tmp/res.zip"
javac -g:none -source 8 -target 8 -Xlint:-options -encoding UTF-8 -classpath "$jar" -d "$tmp/classes" "$tmp/java/local/padside/touch/R.java" src/tablet/*.java
# Match the D8 invocation of the original 3.0.0 signing pipeline.
jar cf "$tmp/app.jar" -C "$tmp/classes" .
java -cp "$jars/d8.jar" com.android.tools.r8.D8 --min-api 31 --lib "$jar" --output "$tmp/dex" "$tmp/app.jar"
(cd "$tmp/dex"; zip -X -q "$tmp/unsigned.apk" classes*.dex)
python3 src/tablet/airplay/embed.py "$tmp/unsigned.apk"
zipalign -f -P 16 4 "$tmp/unsigned.apk" "$tmp/aligned.apk"
name="MorkSidePad-$(aapt2 dump badging "$tmp/aligned.apk" | sed -n "1s/.* versionName='\([^']*\)'.*/\1/p")"
if [[ "$mode" == unsigned ]]; then
  mv "$tmp/aligned.apk" "$out/$name-unsigned.apk"
  exit 0
fi
typeset -a args
if [[ "$mode" == development ]]; then
  # Explicitly disposable. Never consult the login keychain or Android's
  # shared debugging identity, even when building on a developer's own Mac.
  dir="$root/build/test-identities"; mkdir -p "$dir"
  if [[ ! -e "$dir/isolated.p12" ]]; then
    openssl rand -hex 32 > "$dir/isolated.pass"
    keytool -genkeypair -keystore "$dir/isolated.p12" -storetype PKCS12 -alias isolated \
      -storepass:file "$dir/isolated.pass" -keyalg RSA -keysize 3072 -validity 730 \
      -dname "CN=MorkSidePad Isolated Development" -noprompt
  fi
  args=(--ks "$dir/isolated.p12" --ks-key-alias isolated --ks-pass "file:$dir/isolated.pass")
  name="$name-dev"
else
  : "${MORK_ANDROID_KEYSTORE:?Set MORK_ANDROID_KEYSTORE to your external keystore}"
  : "${MORK_ANDROID_ALIAS:?Set MORK_ANDROID_ALIAS to the signing alias}"
  args=(--ks "$MORK_ANDROID_KEYSTORE" --ks-key-alias "$MORK_ANDROID_ALIAS")
  if [[ -n "${MORK_STORE_PASS_FILE:-}" ]];then args+=(--ks-pass "file:$MORK_STORE_PASS_FILE");fi
  if [[ -n "${MORK_KEY_PASS_FILE:-}" ]];then args+=(--key-pass "file:$MORK_KEY_PASS_FILE");fi
fi
java -jar "$jars/apksigner.jar" sign "${args[@]}" --out "$tmp/signed.apk" "$tmp/aligned.apk"
java -jar "$jars/apksigner.jar" verify --verbose "$tmp/signed.apk"
zipalign -c -P 16 4 "$tmp/signed.apk"
aapt2 dump badging "$tmp/signed.apk" | grep -E '^(package:|application-label:|launchable-activity:|targetSdkVersion:|sdkVersion:|native-code:)'
mv "$tmp/signed.apk" "$out/$name.apk"
shasum -a 256 "$out/$name.apk" | cut -d' ' -f1 > "$out/$name.sha256"
print "Built build/android/$name.apk"
