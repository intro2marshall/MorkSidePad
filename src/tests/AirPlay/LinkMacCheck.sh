#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
out=build/214-maclink
sdk=tools/touch-sdk
jdk="$sdk/jdk/Contents/Home/bin"
mkdir -p "$out/classes"
"$sdk/bin/aapt2" compile --dir src/tablet/res -o "$out/res.zip"
"$sdk/bin/aapt2" link --java "$out/java" -I "$sdk/bin/android.jar" --manifest src/tablet/AndroidManifest.xml -o "$out/resources.apk" "$out/res.zip"
"$jdk/javac" -source 8 -target 8 -Xlint:-options -encoding UTF-8 -classpath "$sdk/bin/android.jar" -d "$out/classes" "$out/java/local/padside/touch/R.java" src/tablet/*.java
exports=(--add-exports java.base/sun.security.tools.keytool=ALL-UNNAMED --add-exports java.base/sun.security.x509=ALL-UNNAMED)
cp="$out/classes:$sdk/bin/android.jar"
"$jdk/javac" "${exports[@]}" -classpath "$cp" -d "$out/classes" src/tests/AirPlay/LinkTablet.java

# Substitute only the key provider. Run the real PSA1 signing guard, TLS
# pinning code and request state machine without accessing the Mac keychain.
{ head -n 6 src/Wireless/LANClient.swift; sed -n '/^enum LANPolicy {/,/^}/p' src/Wireless/LANClient.swift; } > "$out/Policy.swift"
{
  sed -E '/^(private )?enum PairIdentity \{/,$d' src/Wireless/LANPeer.swift
  sed -n '/^struct LANPeer:/,/^    static func pair(/p' src/Wireless/LANPeer.swift | sed '/^    static func pair(/d'
  echo '}'
  cat src/Wireless/AirTouchLink.swift src/tests/AirPlay/LinkMac.swift
} > "$out/Fixture.swift"
if grep -q 'SecItemCopyMatching\|SecItemAdd' "$out/Fixture.swift"; then
  print -u2 "The test fixture must use an ephemeral key"
  exit 1
fi
swiftc -swift-version 5 -parse-as-library "$out/Policy.swift" "$out/Fixture.swift" -o "$out/link"
"$out/link" "$jdk/java" "${exports[@]}" -classpath "$cp" local.padside.touch.LinkTablet
