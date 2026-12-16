package dev.flavordrake.app_updater;

import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.SigningInfo;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;

import androidx.annotation.NonNull;
import androidx.core.content.FileProvider;

import java.io.File;
import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * The native half of the self-update hand-off (ported from opsurface's
 * MainActivity, #57). Dart downloads and verifies; only the FileProvider
 * content:// URI and the install intent must be native.
 *
 * SECURITY: the only input from Dart is a path, and it must resolve inside
 * cache/app_updater/; anything else is refused before the provider sees it.
 * verifyApk refuses an archive whose package, versionCode or signers do not
 * follow from the running app, and deletes it.
 */
public class AppUpdaterPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
  private MethodChannel channel;
  private Context context;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    channel = new MethodChannel(binding.getBinaryMessenger(), "dev.flavordrake.app_updater/installer");
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    channel.setMethodCallHandler(null);
    channel = null;
    context = null;
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    switch (call.method) {
      case "cacheDir":
        result.success(context.getCacheDir().getAbsolutePath());
        break;
      case "verifyApk":
        result.success(verifyApk(call.argument("path")));
        break;
      case "installApk":
        result.success(installApk(call.argument("path")));
        break;
      default:
        result.notImplemented();
    }
  }

  /**
   * Null when the APK at [path] is this app, newer, signed by the same signers
   * (or by a rotation lineage that contains the installed signer). Otherwise
   * the file is deleted and {reason, detail} names why. Fails closed: any
   * exception is a refusal.
   */
  private Map<String, String> verifyApk(String path) {
    SignerCheck.Reason reason;
    String detail;
    boolean ours = false;
    try {
      ours = path != null && insideUpdaterCache(new File(path));
      if (!ours) {
        reason = SignerCheck.Reason.UNREADABLE;
        detail = "path is not under cache/app_updater/";
      } else {
        PackageManager pm = context.getPackageManager();
        PackageInfo installed = packageInfo(pm, null);
        PackageInfo archive = packageInfo(pm, path);
        if (archive == null) {
          reason = SignerCheck.Reason.UNREADABLE;
          detail = "Android could not parse the downloaded APK";
        } else {
          reason = SignerCheck.decide(
              installed.packageName, versionCode(installed), signers(installed),
              archive.packageName, versionCode(archive), signers(archive), history(archive));
          detail = reason == null ? null : archive.packageName + " versionCode " + versionCode(archive)
              + " against installed " + installed.packageName + " versionCode " + versionCode(installed);
        }
      }
    } catch (Throwable e) {
      reason = SignerCheck.Reason.ERROR;
      detail = e.toString();
    }
    if (reason == null) return null;
    // Only our own cache file is ever deleted; a path from elsewhere is just refused.
    if (ours && !new File(path).delete() && new File(path).exists()) detail += "; the APK could not be deleted";
    Map<String, String> out = new HashMap<>();
    out.put("reason", reason.wire);
    out.put("detail", detail);
    return out;
  }

  private boolean insideUpdaterCache(File apk) throws java.io.IOException {
    File root = new File(context.getCacheDir(), "app_updater");
    return apk.getCanonicalPath().startsWith(root.getCanonicalPath() + File.separator);
  }

  /** The running app when [archivePath] is null, else the archive; signing certificates on 28+, signatures before. */
  @SuppressWarnings("deprecation")
  private PackageInfo packageInfo(PackageManager pm, String archivePath) throws PackageManager.NameNotFoundException {
    int flags = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
    return archivePath == null ? pm.getPackageInfo(context.getPackageName(), flags) : pm.getPackageArchiveInfo(archivePath, flags);
  }

  @SuppressWarnings("deprecation")
  private static long versionCode(PackageInfo info) {
    return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P ? info.getLongVersionCode() : info.versionCode;
  }

  /** The current signer set; null when Android returned none. */
  @SuppressWarnings("deprecation")
  private static byte[][] signers(PackageInfo info) {
    Signature[] sigs;
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
      SigningInfo si = info.signingInfo;
      if (si == null) return null;
      sigs = si.hasMultipleSigners() ? si.getApkContentsSigners() : currentOf(si.getSigningCertificateHistory());
    } else {
      sigs = info.signatures;
    }
    return bytes(sigs);
  }

  /** The rotation lineage, empty when there is none to honour. */
  private static byte[][] history(PackageInfo info) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return new byte[0][];
    SigningInfo si = info.signingInfo;
    if (si == null || si.hasMultipleSigners() || !si.hasPastSigningCertificates()) return new byte[0][];
    byte[][] out = bytes(si.getSigningCertificateHistory());
    return out == null ? new byte[0][] : out;
  }

  /** getSigningCertificateHistory is oldest first, so the current signer is the last entry. */
  private static Signature[] currentOf(Signature[] history) {
    return history == null || history.length == 0 ? null : new Signature[] {history[history.length - 1]};
  }

  private static byte[][] bytes(Signature[] sigs) {
    if (sigs == null) return null;
    byte[][] out = new byte[sigs.length][];
    for (int i = 0; i < sigs.length; i++) out[i] = sigs[i] == null ? null : sigs[i].toByteArray();
    return out;
  }

  /** False when the install cannot start; the owner is sent to the unknown-apps grant screen. */
  private boolean installApk(String path) {
    if (path == null) return false;
    File apk = new File(path);
    File root = new File(context.getCacheDir(), "app_updater");
    try {
      if (!apk.getCanonicalPath().startsWith(root.getCanonicalPath() + File.separator)) return false;
    } catch (java.io.IOException e) {
      return false;
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !context.getPackageManager().canRequestPackageInstalls()) {
      context.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + context.getPackageName())).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
      return false;
    }
    Uri uri = FileProvider.getUriForFile(context, context.getPackageName() + ".app_updater.fileprovider", apk);
    context.startActivity(new Intent(Intent.ACTION_VIEW)
        .setDataAndType(uri, "application/vnd.android.package-archive")
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    return true;
  }
}
