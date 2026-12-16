package dev.flavordrake.app_updater;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;

import org.junit.Test;

/** The install decision without a device: certificates are opaque byte arrays here. */
public class SignerCheckTest {
  private static final String PKG = "dev.example.app";
  private static final byte[] A = {1, 2, 3};
  private static final byte[] A_COPY = {1, 2, 3};
  private static final byte[] B = {4, 5, 6};
  private static final byte[] C = {7, 8, 9};
  private static final byte[][] NONE = new byte[0][];

  private static byte[][] certs(byte[]... c) {
    return c;
  }

  @Test
  public void sameSignerSameBytesNewerVersionIsAccepted() {
    assertNull(SignerCheck.decide(PKG, 7, certs(A), PKG, 8, certs(A_COPY), NONE));
  }

  @Test
  public void multipleSignersMatchAsASetInAnyOrder() {
    assertNull(SignerCheck.decide(PKG, 7, certs(A, B), PKG, 8, certs(B, A), NONE));
  }

  @Test
  public void aDifferentSignerIsRefused() {
    assertEquals(SignerCheck.Reason.SIGNER_MISMATCH, SignerCheck.decide(PKG, 7, certs(A), PKG, 8, certs(B), NONE));
  }

  @Test
  public void aSubsetOrSupersetOfSignersIsRefused() {
    assertEquals(SignerCheck.Reason.SIGNER_MISMATCH, SignerCheck.decide(PKG, 7, certs(A, B), PKG, 8, certs(A), NONE));
    assertEquals(SignerCheck.Reason.SIGNER_MISMATCH, SignerCheck.decide(PKG, 7, certs(A), PKG, 8, certs(A, B), NONE));
  }

  @Test
  public void aRotatedSignerWhoseLineageHoldsTheInstalledSignerIsAccepted() {
    assertNull(SignerCheck.decide(PKG, 7, certs(A), PKG, 8, certs(B), certs(A, B)));
  }

  @Test
  public void aLineageWithoutTheInstalledSignerIsRefused() {
    assertEquals(SignerCheck.Reason.SIGNER_MISMATCH, SignerCheck.decide(PKG, 7, certs(A), PKG, 8, certs(B), certs(C, B)));
  }

  @Test
  public void aMultiSignerInstallIsNotSatisfiedByALineage() {
    assertEquals(SignerCheck.Reason.SIGNER_MISMATCH, SignerCheck.decide(PKG, 7, certs(A, C), PKG, 8, certs(B), certs(A, C, B)));
  }

  @Test
  public void anotherPackageIsRefusedEvenWithTheSameSigner() {
    assertEquals(SignerCheck.Reason.PACKAGE_MISMATCH, SignerCheck.decide(PKG, 7, certs(A), "dev.other.app", 8, certs(A), NONE));
  }

  @Test
  public void theSameOrALowerVersionCodeIsRefused() {
    assertEquals(SignerCheck.Reason.NOT_NEWER, SignerCheck.decide(PKG, 7, certs(A), PKG, 7, certs(A), NONE));
    assertEquals(SignerCheck.Reason.NOT_NEWER, SignerCheck.decide(PKG, 7, certs(A), PKG, 6, certs(A), NONE));
  }

  @Test
  public void missingOrEmptyCertificatesAreUnreadableNotAMatch() {
    assertEquals(SignerCheck.Reason.UNREADABLE, SignerCheck.decide(PKG, 7, certs(A), PKG, 8, null, NONE));
    assertEquals(SignerCheck.Reason.UNREADABLE, SignerCheck.decide(PKG, 7, certs(A), PKG, 8, NONE, NONE));
    assertEquals(SignerCheck.Reason.UNREADABLE, SignerCheck.decide(PKG, 7, certs(A), PKG, 8, certs(new byte[0]), NONE));
    assertEquals(SignerCheck.Reason.UNREADABLE, SignerCheck.decide(PKG, 7, null, PKG, 8, certs(A), NONE));
    assertEquals(SignerCheck.Reason.UNREADABLE, SignerCheck.decide(PKG, 7, certs(A), null, 8, certs(A), NONE));
  }

  @Test
  public void wireNamesMatchDart() {
    assertEquals("signerMismatch", SignerCheck.Reason.SIGNER_MISMATCH.wire);
    assertEquals("packageMismatch", SignerCheck.Reason.PACKAGE_MISMATCH.wire);
    assertEquals("notNewer", SignerCheck.Reason.NOT_NEWER.wire);
    assertEquals("unreadable", SignerCheck.Reason.UNREADABLE.wire);
    assertEquals("error", SignerCheck.Reason.ERROR.wire);
  }

  @Test
  public void signingInfoSignersWinWhenPresent() {
    byte[][] picked = SignerCheck.pick(certs(B), certs(A));
    assertEquals(1, picked.length);
    assertEquals(B, picked[0]);
  }

  @Test
  public void aNullSigningInfoFallsBackToLegacySignatures() {
    // API 28-29 can return a null signingInfo for an archive; the legacy
    // signatures from GET_SIGNATURES then carry the decision.
    byte[][] archive = SignerCheck.pick(null, certs(A_COPY));
    assertNull(SignerCheck.decide(PKG, 7, certs(A), PKG, 8, archive, NONE));
    assertEquals(SignerCheck.Reason.SIGNER_MISMATCH, SignerCheck.decide(PKG, 7, certs(A), PKG, 8, SignerCheck.pick(null, certs(B)), NONE));
  }

  @Test
  public void neitherSourceIsUnreadable() {
    assertEquals(SignerCheck.Reason.UNREADABLE, SignerCheck.decide(PKG, 7, certs(A), PKG, 8, SignerCheck.pick(null, null), NONE));
  }
}
