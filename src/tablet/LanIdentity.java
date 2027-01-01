package local.padside.touch;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.net.Socket;
import java.security.GeneralSecurityException;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.Principal;
import java.security.PrivateKey;
import java.security.cert.X509Certificate;
import java.security.spec.ECGenParameterSpec;
import java.util.Date;
import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.X509ExtendedKeyManager;
import javax.security.auth.x500.X500Principal;

/** Dedicated non-exportable app identity. Only the leaf fingerprint is shared over USB. */
final class LanIdentity extends X509ExtendedKeyManager {
    private static final String ALIAS="padside.lan.tls.v1";
    private final X509Certificate certificate;
    private final PrivateKey signer;
    private final SSLContext tls;
    final byte[] fingerprint;

    static LanIdentity load()throws Exception{return load(true);}
    static LanIdentity existing()throws Exception{return load(false);}
    private static synchronized LanIdentity load(boolean create)throws Exception{
        KeyStore store=KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if(!store.containsAlias(ALIAS)){
            if(!create)throw new GeneralSecurityException();
            KeyPairGenerator keys=KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC,"AndroidKeyStore");
            long now=System.currentTimeMillis();
            keys.initialize(new KeyGenParameterSpec.Builder(ALIAS,
                    KeyProperties.PURPOSE_SIGN|KeyProperties.PURPOSE_VERIFY)
                .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                // Conscrypt can pass a prehashed ECDSA transcript to AndroidKeyStore.
                .setDigests(KeyProperties.DIGEST_SHA256,KeyProperties.DIGEST_NONE)
                .setCertificateSubject(new X500Principal("CN=PadSide"))
                .setCertificateNotBefore(new Date(now-86400000L))
                .setCertificateNotAfter(new Date(now+3650L*86400000L)).build());
            keys.generateKeyPair();
        }
        return new LanIdentity(store);
    }
    private LanIdentity(KeyStore store)throws Exception{
        certificate=(X509Certificate)store.getCertificate(ALIAS);
        signer=(PrivateKey)store.getKey(ALIAS,null);
        if(certificate==null || signer==null)throw new GeneralSecurityException();
        certificate.checkValidity();
        certificate.verify(certificate.getPublicKey());
        fingerprint=MessageDigest.getInstance("SHA-256").digest(certificate.getEncoded());
        tls=SSLContext.getInstance("TLSv1.3");
        tls.init(new KeyManager[]{this},null,null);
    }
    SSLServerSocket listener()throws Exception{
        SSLServerSocket socket=(SSLServerSocket)tls.getServerSocketFactory().createServerSocket();
        try{
            socket.setUseClientMode(false);
            socket.setEnabledProtocols(new String[]{"TLSv1.3"});
            return socket;
        }catch(RuntimeException e){socket.close();throw e;}
    }
    @Override public String[] getServerAliases(String type,Principal[] issuers){
        return "EC".equals(type) ? new String[]{ALIAS}:null;
    }
    @Override public String chooseServerAlias(String type,Principal[] issuers,Socket socket){
        return "EC".equals(type) ? ALIAS:null;
    }
    @Override public String chooseEngineServerAlias(String type,Principal[] issuers,SSLEngine engine){
        return "EC".equals(type) ? ALIAS:null;
    }
    @Override public String[] getClientAliases(String type,Principal[] issuers){return null;}
    @Override public String chooseClientAlias(String[] types,Principal[] issuers,Socket socket){return null;}
    @Override public X509Certificate[] getCertificateChain(String alias){
        return ALIAS.equals(alias) ? new X509Certificate[]{certificate}:null;
    }
    @Override public PrivateKey getPrivateKey(String alias){return ALIAS.equals(alias)?signer:null;}
}
