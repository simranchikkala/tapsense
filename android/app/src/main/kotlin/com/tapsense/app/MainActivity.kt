package com.tapsense.app
// TapSense — android/app/src/main/kotlin/<your/package/path>/MainActivity.kt
//
// KEEP your existing first line (`package com.something.tapsense`) and replace
// everything below it with this file's content (from `import` down).
//
// Adds a small channel "tapsense/apps":
//   listLaunchableApps → [{package, label, icon (PNG bytes)}]   ("Pay with…")
//   launchApp(package) → true/false
//   hasUsageAccess / openUsageAccessSettings / foregroundAppsSince(sinceMs)
//     → which apps came to the front recently (QR payment detection).
//       Needs the user to allow Usage Access in Settings; sees only app
//       names and times, never what's inside the apps.
// Needs the <queries> LAUNCHER entry in AndroidManifest.xml (no
// QUERY_ALL_PACKAGES permission, which Google Play restricts).

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Process
import android.provider.Settings
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "tapsense/apps"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listLaunchableApps" -> {
                        // Loading icons takes a moment — do it off the UI thread.
                        Thread {
                            try {
                                val apps = listApps()
                                runOnUiThread { result.success(apps) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("LIST_FAILED", e.message, null) }
                            }
                        }.start()
                    }
                    "launchApp" -> {
                        val pkg = call.argument<String>("package")
                        val intent = pkg?.let { packageManager.getLaunchIntentForPackage(it) }
                        if (intent == null) {
                            result.success(false)
                        } else {
                            try {
                                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(intent)
                                result.success(true)
                            } catch (e: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    // ── QR payment detection (Usage Access) ───────────────────
                    "hasUsageAccess" -> result.success(hasUsageAccess())
                    "openUsageAccessSettings" -> {
                        try {
                            val i = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)
                            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "foregroundAppsSince" -> {
                        // Apps brought to the front since the given time (ms).
                        // Only package names, labels and times — never content.
                        val since = (call.argument<Number>("sinceMs") ?: 0).toLong()
                        Thread {
                            val apps = try { foregroundAppsSince(since) } catch (e: Exception) { emptyList() }
                            runOnUiThread { result.success(apps) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun listApps(): List<Map<String, Any>> {
        val pm = packageManager
        val main = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val infos = if (Build.VERSION.SDK_INT >= 33) {
            pm.queryIntentActivities(main, PackageManager.ResolveInfoFlags.of(0L))
        } else {
            @Suppress("DEPRECATION")
            pm.queryIntentActivities(main, 0)
        }
        return infos
            .filter { it.activityInfo.packageName != packageName } // not TapSense itself
            .distinctBy { it.activityInfo.packageName }
            .map { ri ->
                mapOf(
                    "package" to ri.activityInfo.packageName,
                    "label" to ri.loadLabel(pm).toString(),
                    "icon" to drawableToPng(ri.loadIcon(pm))
                )
            }
            .sortedBy { (it["label"] as String).lowercase() }
    }

    private fun hasUsageAccess(): Boolean {
        val ops = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= 29) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(), packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(), packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun foregroundAppsSince(sinceMs: Long): List<Map<String, Any>> {
        if (!hasUsageAccess()) return emptyList()
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val now = System.currentTimeMillis()
        val events = usm.queryEvents(maxOf(sinceMs, now - 10 * 60 * 1000L), now)
        // ACTIVITY_RESUMED (API 29+) and the older MOVE_TO_FOREGROUND are both 1.
        val resumed = 1
        val out = mutableListOf<Map<String, Any>>()
        val e = UsageEvents.Event()
        while (events.hasNextEvent()) {
            events.getNextEvent(e)
            if (e.eventType != resumed || e.packageName == packageName) continue
            val label = try {
                packageManager.getApplicationLabel(
                    packageManager.getApplicationInfo(e.packageName, 0)).toString()
            } catch (x: Exception) { e.packageName }
            out.add(mapOf("package" to e.packageName, "label" to label,
                          "timeMs" to e.timeStamp))
        }
        return out
    }

    private fun drawableToPng(d: Drawable, size: Int = 96): ByteArray {
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        d.setBounds(0, 0, size, size)
        d.draw(canvas)
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
        return out.toByteArray()
    }
}