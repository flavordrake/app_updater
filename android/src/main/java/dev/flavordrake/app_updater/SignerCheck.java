package dev.flavordrake.app_updater;

import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;

/**
 * The install decision for a downloaded APK, kept free of Android types so a
 * plain JUnit test covers it: certificates arrive as encoded byte arrays
 * (Signature.toByteArray()), the verdict leaves as a {@link Reason} or null.
 */
final class SignerCheck {
  private SignerCheck() {}

  /** Why an archive is refused. The wire names are what Dart's ApkRejection parses. */
  enum Reason {
    UNREADABLE("unreadable"),
    PACKAGE_MISMATCH("packageMismatch"),
    NOT_NEWER("notNewer"),
    SIGNER_MISMATCH("signerMismatch"),
    ERROR("error");

    final String wire;

    Reason(String wire) {
      this.wire = wire;
    }
  }

  /**
   * Null when the archive may be handed to the installer.
   *
   * @param installedSigners the running app's current signer set
   * @param archiveSigners the archive's current signer set
   * @param archiveHistory the archive's rotation lineage, oldest first; empty
   *     when it has none (pre-28, multiple signers, or no rotation)
   */
  static Reason decide(
      String installedPackage, long installedVersionCode, byte[][] installedSigners,
      String archivePackage, long archiveVersionCode, byte[][] archiveSigners, byte[][] archiveHistory) {
    if (archivePackage == null || isEmpty(archiveSigners) || isEmpty(installedSigners)) return Reason.UNREADABLE;
    if (!archivePackage.equals(installedPackage)) return Reason.PACKAGE_MISMATCH;
    if (archiveVersionCode <= installedVersionCode) return Reason.NOT_NEWER;
    Set<String> installed = keys(installedSigners);
    if (installed.equals(keys(archiveSigners))) return null;
    // Rotation: Android itself accepts an update whose lineage contains the
    // installed signer; a multi-signer install has no lineage, so it must match exactly.
    if (installed.size() == 1 && archiveHistory != null && keys(archiveHistory).containsAll(installed)) return null;
    return Reason.SIGNER_MISMATCH;
  }

  /**
   * The signer set to compare: signingInfo's when Android returned one, else
   * the legacy GET_SIGNATURES array (API 28-29 can leave an archive's
   * signingInfo null). Null when neither is present, which decide() refuses.
   */
  static byte[][] pick(byte[][] fromSigningInfo, byte[][] fromSignatures) {
    return fromSigningInfo != null ? fromSigningInfo : fromSignatures;
  }

  private static boolean isEmpty(byte[][] certs) {
    if (certs == null || certs.length == 0) return true;
    for (byte[] c : certs) if (c == null || c.length == 0) return true;
    return false;
  }

  /** Byte-content keys, so set equality ignores order and array identity. */
  private static Set<String> keys(byte[][] certs) {
    Set<String> out = new HashSet<>();
    for (byte[] c : certs) if (c != null) out.add(Arrays.toString(c));
    return out;
  }
}
