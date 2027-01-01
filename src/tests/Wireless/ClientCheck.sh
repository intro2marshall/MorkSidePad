#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../../.."
out="$PWD/build/lan/mac"
case "${#}:${1:-}" in
    0:) ;;
    1:--desktop) out="$out-desktop" ;;
    1:--lock) out="$out-lock" ;;
    *) print -u2 "usage: $0 [--desktop|--lock]"; exit 2 ;;
esac
mkdir -p "$out"
jdk="$PWD/tools/touch-sdk/jdk/Contents/Home/bin"
exports=(--add-exports java.base/sun.security.tools.keytool=ALL-UNNAMED --add-exports java.base/sun.security.x509=ALL-UNNAMED)
"$jdk/javac" "${exports[@]}" -d "$out" src/tablet/{LanProtocol,AudioFrames,LanAudio,LanScreenLock}.java src/tests/Wireless/ClientTablet.java
# Inject only an ephemeral test signer, never use the application identity.
cat > "$out/ClientPeer.swift" <<'STUB'
import Foundation
import CryptoKit
struct LANPeer {
    let address = ""
    let port: UInt16
    let fingerprint: Data
    var service: String { LANPolicy.service(fingerprint) }
    var fixture = P256.Signing.PrivateKey()
    var clientHint: Data? { Data(SHA256.hash(data:fixture.publicKey.x963Representation)) }
    var delay: TimeInterval = 0
    var beforeSign: (() -> Void)? = nil
    func sign(_ data: Data, active: () -> Bool) throws -> Data {
        beforeSign?()
        if delay > 0 { Thread.sleep(forTimeInterval:delay) }
        return try fixture.signature(for:data).derRepresentation
    }
}
STUB
# Keep the real LANClient callbacks. Replace network discovery in this
# fixture only, after production has rejected any invalid peers.
grep -q '^        let paths = NWPathMonitor()$' src/Wireless/LANClient.swift
sed '/^        let paths = NWPathMonitor()$/i\
        if peer.address.isEmpty {return loopbackFixture();}
' src/Wireless/LANClient.swift > "$out/ClientTests.swift"
cat src/tests/Wireless/{ClientTests,DesktopTests,LockTests}.swift >> "$out/ClientTests.swift"
swiftc -swift-version 5 -parse-as-library "$out/ClientPeer.swift" src/Wireless/{LANText,LANAudio,LANBridge}.swift "$out/ClientTests.swift" -o "$out/client-tests"
"$out/client-tests" "$jdk/java" "${exports[@]}" -cp "$out" local.padside.touch.ClientTablet "$@"
