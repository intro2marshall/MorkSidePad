#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
out=build/214-link
sdk=tools/touch-sdk
jdk="$sdk/jdk/Contents/Home/bin"
mkdir -p "$out/classes"
"$sdk/bin/aapt2" compile --dir src/tablet/res -o "$out/res.zip"
"$sdk/bin/aapt2" link --java "$out/java" -I "$sdk/bin/android.jar" --manifest src/tablet/AndroidManifest.xml -o "$out/resources.apk" "$out/res.zip"
"$jdk/javac" -source 8 -target 8 -Xlint:-options -encoding UTF-8 -classpath "$sdk/bin/android.jar" -d "$out/classes" "$out/java/local/padside/touch/R.java" src/tablet/*.java src/tests/AirPlay/LinkTests.java src/tests/Wireless/AndroidLanTests.java
for test in LinkTests AndroidLanTests; do
  "$jdk/java" -cp "$out/classes:$sdk/bin/android.jar" local.padside.touch.$test
done
