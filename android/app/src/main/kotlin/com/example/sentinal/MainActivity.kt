package com.example.sentinal

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val backgroundVoiceChannel = "sentinal/background_voice"
    private val deviceActionsChannel = "sentinal/device_actions"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, backgroundVoiceChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startBackgroundService" -> {
                        val intent = Intent(this, ForegroundService::class.java)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    }

                    "stopBackgroundService" -> {
                        val intent = Intent(this, ForegroundService::class.java)
                        stopService(intent)
                        result.success(true)
                    }

                    "requestBatteryOptimizationDisable" -> {
                        requestBatteryOptimizationDisable()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deviceActionsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openApp" -> {
                        val packageName = call.argument<String>("packageName") ?: ""
                        result.success(openAppByPackage(packageName))
                    }
                    "openAppByName" -> {
                        val appName = call.argument<String>("appName") ?: ""
                        result.success(openAppByName(appName))
                    }
                    "callPhone" -> {
                        val phoneNumber = call.argument<String>("phoneNumber") ?: ""
                        result.success(callPhoneNumber(phoneNumber))
                    }
                    "listInstalledApps" -> {
                        result.success(listInstalledApps())
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun requestBatteryOptimizationDisable() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val pm = getSystemService(POWER_SERVICE) as PowerManager
        if (!pm.isIgnoringBatteryOptimizations(packageName)) {
            val intent = Intent(
                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                Uri.parse("package:$packageName")
            )
            startActivity(intent)
        }
    }

    private fun openAppByPackage(packageName: String): Boolean {
        if (packageName.isBlank()) return false
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName) ?: return false
        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            startActivity(launchIntent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openAppByName(appName: String): Boolean {
        if (appName.isBlank()) return false
        val normalizedQuery = normalize(appName)
        val launcherIntent = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
        }
        val apps = packageManager.queryIntentActivities(launcherIntent, 0)
        if (apps.isEmpty()) return false

        data class Candidate(val packageName: String, val score: Int)
        var best: Candidate? = null

        for (app in apps) {
            val label = normalize(app.loadLabel(packageManager).toString())
            val pkg = app.activityInfo.packageName.lowercase()
            if (label.isBlank()) continue

            var score = 0
            if (label == normalizedQuery) score += 1000
            if (label.startsWith(normalizedQuery)) score += 700
            if (label.contains(normalizedQuery)) score += 500
            if (pkg.contains(normalizedQuery)) score += 350

            val distance = levenshtein(label, normalizedQuery)
            if (distance <= 2) score += 300
            if (distance <= 1) score += 200

            // Token overlap helps with phrases like "open youtube music".
            val labelTokens = label.split(" ").filter { it.isNotBlank() }.toSet()
            val queryTokens = normalizedQuery.split(" ").filter { it.isNotBlank() }.toSet()
            val overlap = labelTokens.intersect(queryTokens).size
            score += overlap * 120

            if (score > 0 && (best == null || score > best!!.score)) {
                best = Candidate(app.activityInfo.packageName, score)
            }
        }

        val bestPackage = best?.packageName ?: return false
        val launchIntent = packageManager.getLaunchIntentForPackage(bestPackage) ?: return false

        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            startActivity(launchIntent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun callPhoneNumber(phoneNumber: String): Boolean {
        if (phoneNumber.isBlank()) return false

        val hasPermission = ContextCompat.checkSelfPermission(
            this,
            android.Manifest.permission.CALL_PHONE
        ) == PackageManager.PERMISSION_GRANTED

        if (!hasPermission) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(android.Manifest.permission.CALL_PHONE),
                1001
            )
            return false
        }

        val intent = Intent(Intent.ACTION_CALL, Uri.parse("tel:$phoneNumber"))
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun normalize(text: String): String {
        return text.lowercase().replace(Regex("[^a-z0-9 ]"), " ").trim()
    }

    private fun levenshtein(a: String, b: String): Int {
        if (a == b) return 0
        if (a.isEmpty()) return b.length
        if (b.isEmpty()) return a.length

        val dp = Array(a.length + 1) { IntArray(b.length + 1) }
        for (i in 0..a.length) dp[i][0] = i
        for (j in 0..b.length) dp[0][j] = j

        for (i in 1..a.length) {
            for (j in 1..b.length) {
                val cost = if (a[i - 1] == b[j - 1]) 0 else 1
                dp[i][j] = minOf(
                    dp[i - 1][j] + 1,
                    dp[i][j - 1] + 1,
                    dp[i - 1][j - 1] + cost
                )
            }
        }
        return dp[a.length][b.length]
    }

    private fun listInstalledApps(): List<String> {
        val launcherIntent = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
        }
        val apps = packageManager.queryIntentActivities(launcherIntent, 0)
        val labels = apps
            .map { it.loadLabel(packageManager).toString() }
            .filter { it.isNotBlank() }
            .distinct()
            .sortedBy { it.lowercase() }
        return labels
    }
}
