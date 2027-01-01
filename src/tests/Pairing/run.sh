#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../../.."
zsh src/tests/Pairing/LeaseChecks.sh
out=$(mktemp -d "${TMPDIR:-/tmp}/morksidepair.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
if [[ -n "${JAVA_HOME:-}" ]]; then
  bin="$JAVA_HOME/bin"
elif [[ -x tools/touch-sdk/jdk/Contents/Home/bin/javac ]]; then
  bin="$PWD/tools/touch-sdk/jdk/Contents/Home/bin"
else
  bin="$(dirname "$(command -v javac)")"
fi
exports=(--add-exports java.base/sun.security.tools.keytool=ALL-UNNAMED --add-exports java.base/sun.security.x509=ALL-UNNAMED)
"$bin/javac" "${exports[@]}" -d "$out" src/tablet/{LanProtocol,LanPairHosts,LanPairProtocol,LanPairStore,LanPairReturn}.java src/tests/Pairing/fixture/*.java src/tests/Pairing/PairingTablet.java
# Use memory-only signing identities. No credential APIs, preferences, device
# discovery, persistent file, or application store are accessed in these cases.
cat > "$out/Identity.swift" <<'SWIFT'
import Foundation
import CryptoKit
enum PairIdentity {
    private static let key=P256.Signing.PrivateKey()
    static var signs=0,bad=false
    static func publicPoint(active:()->Bool={true})throws->Data {key.publicKey.x963Representation}
    static func approveEnrollment(_ data:Data,active:()->Bool)throws->Data{
        signs+=1
        return try (bad ? P256.Signing.PrivateKey() : key).signature(for:data).derRepresentation
    }
}
SWIFT
sed -n '/^enum PairError:/,/^}/p' src/Wireless/LANPeer.swift >> "$out/Identity.swift"
sed -n '/^struct LANPeer:/,/^    private static let pref=/p' src/Wireless/LANPeer.swift | sed '$d' >> "$out/Identity.swift"
echo '    static var saved:Self?' >> "$out/Identity.swift"
sed -n '/^    var valid:Bool/,/^    func save()/p' src/Wireless/LANPeer.swift | sed '$d' >> "$out/Identity.swift"
echo '    func sign(_ data:Data,active:()->Bool)throws->Data{fatalError("ordinary stream outside this test")} }' >> "$out/Identity.swift"
cat src/Wireless/LANEnrollment.swift src/tests/Pairing/PairingTests.swift > "$out/Enrollment.swift"
# Only the loopback socket is real. USB router and commands are fixture-only.
echo 'import Foundation' > "$out/Listener.swift"
sed -n '/^class USBListener {/,/^}/p' src/Native/TouchPipe.swift >> "$out/Listener.swift"
swiftc -swift-version 5 -parse-as-library "$out/Listener.swift" src/Wireless/WiredReturn.swift src/tests/Pairing/ReturnChecks.swift "$out/Identity.swift" src/Wireless/{LANText,LANAudio,LANBridge,LANClient}.swift "$out/Enrollment.swift" src/tests/Pairing/WindowChecks.swift -o "$out/check"
"$out/check" "$bin/java" "${exports[@]}" -cp "$out" local.padside.touch.PairingTablet
