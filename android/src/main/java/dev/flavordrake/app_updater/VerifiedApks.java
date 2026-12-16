package dev.flavordrake.app_updater;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;

/**
 * Files that passed verifyApk in this process, keyed by canonical path with
 * the sha256 of the bytes that passed. installApk hands off only a file whose
 * bytes still hash the same, so the gate holds for callers that skip Dart's
 * install() and so a file swapped after verification is refused.
 */
final class VerifiedApks {
  private final Map<String, byte[]> digests = new HashMap<>();

  synchronized void record(File apk) throws IOException {
    digests.put(apk.getCanonicalPath(), sha256(apk));
  }

  synchronized boolean isVerified(File apk) {
    try {
      byte[] expected = digests.get(apk.getCanonicalPath());
      return expected != null && apk.isFile() && Arrays.equals(expected, sha256(apk));
    } catch (IOException e) {
      return false;
    }
  }

  private static byte[] sha256(File f) throws IOException {
    MessageDigest md;
    try {
      md = MessageDigest.getInstance("SHA-256");
    } catch (NoSuchAlgorithmException e) {
      throw new IOException(e);
    }
    try (InputStream in = new FileInputStream(f)) {
      byte[] buf = new byte[1 << 16];
      for (int n; (n = in.read(buf)) > 0; ) md.update(buf, 0, n);
    }
    return md.digest();
  }
}
