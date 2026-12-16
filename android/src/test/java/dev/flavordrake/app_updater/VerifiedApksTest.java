package dev.flavordrake.app_updater;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import java.io.File;
import java.nio.file.Files;

import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

/** installApk hands off only a file whose bytes passed verifyApk in this process. */
public class VerifiedApksTest {
  @Rule public TemporaryFolder tmp = new TemporaryFolder();

  private File apk(String name, String bytes) throws Exception {
    File f = tmp.newFile(name);
    Files.write(f.toPath(), bytes.getBytes("UTF-8"));
    return f;
  }

  @Test
  public void aRecordedFileIsVerified() throws Exception {
    VerifiedApks v = new VerifiedApks();
    File f = apk("a.apk", "verified bytes");
    v.record(f);
    assertTrue(v.isVerified(f));
  }

  @Test
  public void aFileNeverRecordedIsNotVerified() throws Exception {
    assertFalse(new VerifiedApks().isVerified(apk("a.apk", "bytes")));
  }

  @Test
  public void aFileChangedAfterVerificationIsNotVerified() throws Exception {
    VerifiedApks v = new VerifiedApks();
    File f = apk("a.apk", "verified bytes");
    v.record(f);
    Files.write(f.toPath(), "swapped bytes".getBytes("UTF-8"));
    assertFalse(v.isVerified(f));
  }

  @Test
  public void anotherPathWithTheSameBytesIsNotVerified() throws Exception {
    VerifiedApks v = new VerifiedApks();
    v.record(apk("a.apk", "same bytes"));
    assertFalse(v.isVerified(apk("b.apk", "same bytes")));
  }

  @Test
  public void aMissingFileIsNotVerified() throws Exception {
    VerifiedApks v = new VerifiedApks();
    File f = apk("a.apk", "bytes");
    v.record(f);
    assertTrue(f.delete());
    assertFalse(v.isVerified(f));
  }
}
