#!/bin/sh
# Real framework layout and activity lifecycle tests in an isolated Robolectric environment.
# Supply JAVA_HOME for JDK 21 or newer, Maven 3.9+, aapt2 and ANDROID_JAR (API 35 or newer).
set -eu
cd "$(dirname "$0")/../../../.."
root=$PWD
sdk=${MORK_ANDROID_TOOLS:-"$root/tools/touch-sdk"}
jar=${ANDROID_JAR:-"$sdk/bin/android.jar"}
if [ -n "${JAVA_HOME:-}" ];then PATH="$JAVA_HOME/bin:$PATH"
elif [ -x "$sdk/jdk/Contents/Home/bin/javac" ];then
    JAVA_HOME="$sdk/jdk/Contents/Home";export JAVA_HOME;PATH="$JAVA_HOME/bin:$PATH"
fi
if [ -x "$sdk/bin/aapt2" ];then PATH="$sdk/bin:$PATH";fi
for tool in mvn aapt2 javac java unzip;do
    command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }
done
major=$(javac -version 2>&1 | awk '/^javac /{split($2,v,".");print v[1]}')
if [ "${major:-0}" -lt 21 ];then
    echo "Set JAVA_HOME to JDK 21 or newer for the complete API 31–37 suite" >&2; exit 1
fi
[ -f "$jar" ] || { echo "Set ANDROID_JAR to an installed android.jar" >&2; exit 1; }
cache=${MORK_ANDROID_TEST_CACHE:-"$root/build/tablet-ui-deps"}
output=${MORK_ANDROID_SCREENSHOTS:-"$root/build/tablet-ui"}
mkdir -p "$cache/m2" "$output"
cache=$(cd "$cache" && pwd);output=$(cd "$output" && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/mork-ui.XXXXXXXX")
trap 'rm -rf "$d"' EXIT
mkdir -p "$d/gen" "$d/classes" "$d/libs"
echo '<settings/>' >"$d/settings.xml"
repository=https://repo.maven.apache.org/maven2
set --
if [ "${MORK_OFFLINE:-0}" = 1 ];then
    set -- --offline
    repository=$(python3 -c 'from pathlib import Path;import sys;print(Path(sys.argv[1]).as_uri())' "$cache/m2")
fi
mvn "$@" --batch-mode --settings "$d/settings.xml" -Dmaven.repo.local="$cache/m2" \
    -f src/tests/Android/ui/pom.xml org.apache.maven.plugins:maven-dependency-plugin:3.8.1:copy-dependencies \
    -DoutputDirectory="$d/libs" --no-transfer-progress
for file in "$d"/libs/*.aar;do unzip -p "$file" classes.jar > "$file.jar";done
aapt2 compile --dir src/tablet/res -o "$d/res.zip"
aapt2 link --manifest src/tablet/AndroidManifest.xml -I "$jar" --java "$d/gen" -o "$d/base.apk" "$d/res.zip"
javac --release 11 -encoding UTF-8 -cp "$jar" -d "$d/classes" \
    src/tablet/*.java "$d/gen/local/padside/touch/R.java"
cp="$d/libs/*:$d/classes:$jar"
javac --release 11 -encoding UTF-8 -cp "$cp" -d "$d/classes" src/tests/Android/ui/TabletRenderTest.java
mkdir -p "$d/classes/com/android/tools"
cat >"$d/classes/com/android/tools/test_config.properties" <<EOF
android_merged_manifest=$root/src/tablet/AndroidManifest.xml
android_merged_resources=$root/src/tablet/res
android_resource_apk=$d/base.apk
android_custom_package=local.padside.touch
EOF
cd "$output"
java -Duser.home="$d" -Dmaven.repo.local="$cache/m2" -Drobolectric.dependency.repo.url="$repository" \
    -Drobolectric.usePreinstrumentedJars=true -Djava.awt.headless=true -Xmx1500m -cp "$cp" \
    org.junit.runner.JUnitCore local.padside.touch.TabletRenderTest
