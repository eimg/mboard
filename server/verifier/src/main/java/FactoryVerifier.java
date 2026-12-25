import com.android.keyattestation.verifier.AttestationApplicationId;
import com.android.keyattestation.verifier.AttestationApplicationIdConstraint;
import com.android.keyattestation.verifier.AttestationPackageInfo;
import com.android.keyattestation.verifier.ConstraintConfig;
import com.android.keyattestation.verifier.VerificationResult;
import com.android.keyattestation.verifier.Verifier;
import com.android.keyattestation.verifier.challengecheckers.ChallengeMatcher;
import com.android.keyattestation.verifier.provider.KeyAttestationCertPath;
import com.android.keyattestation.verifier.provider.ProvisioningMethod;
import com.google.protobuf.ByteString;
import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.InputStreamReader;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.cert.CertificateFactory;
import java.security.cert.TrustAnchor;
import java.security.cert.X509Certificate;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.HashSet;
import java.util.Set;

/** One private pipe per verification. No network, files, logs or client-supplied trust roots. */
public final class FactoryVerifier {
    private static String verify(BufferedReader input) throws Exception {
        var b64 = Base64.getDecoder();
        var app = new AttestationApplicationId(
            Set.of(new AttestationPackageInfo(input.readLine(), new BigInteger(input.readLine()))),
            Set.of(ByteString.copyFrom(b64.decode(input.readLine()))));
        var challenge = new ChallengeMatcher(b64.decode(input.readLine()));
        var revoked = new HashSet<>(Arrays.asList(input.readLine().split(" ")));
        var factory = CertificateFactory.getInstance("X.509");
        var chain = new ArrayList<X509Certificate>();
        // Python supplies three certificates followed by its own pinned anchor.
        for (int i = 0; i < 4; i++) {
            var bytes = b64.decode(input.readLine());
            var cert = (X509Certificate) factory.generateCertificate(new ByteArrayInputStream(bytes));
            if (!Arrays.equals(bytes, cert.getEncoded())) return "invalid";
            chain.add(cert);
        }
        if (input.readLine() != null) return "invalid";
        var path = new KeyAttestationCertPath(chain);
        if (path.provisioningMethod() != ProvisioningMethod.FACTORY_PROVISIONED) return "nonfactory";
        var anchor = new TrustAnchor(chain.getLast(), null);
        var config = new ConstraintConfig(false, AttestationApplicationIdConstraint.STRICT.INSTANCE);
        var verifier = new Verifier(() -> Set.of(anchor), () -> revoked, Instant::now, app, config);
        var result = verifier.verify(chain, challenge);
        if (result instanceof VerificationResult.Success ok
                && ok.getPublicKey().equals(chain.getFirst().getPublicKey())) return "verified";
        if (result instanceof VerificationResult.PathValidationFailure) return "path";
        if (result instanceof VerificationResult.ConstraintViolation) return "constraint";
        if (result instanceof VerificationResult.ExtensionParsingFailure) return "extension";
        return "invalid";
    }

    public static void main(String[] args) {
        try (var in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.US_ASCII))) {
            System.out.println(verify(in));
        } catch (Exception e) {
            System.out.println("invalid");
        }
    }
}
