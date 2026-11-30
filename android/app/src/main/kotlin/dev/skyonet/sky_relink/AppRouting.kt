package dev.skyonet.sky_relink

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.system.OsConstants

data class AppRouting(val direct: Boolean, val exceptions: Set<String>) {
    companion object {
        fun read(context: Context): AppRouting {
            val prefs = context.getSharedPreferences("app-routing", Context.MODE_PRIVATE)
            return AppRouting(prefs.getBoolean("direct", false), prefs.getStringSet("packages", emptySet()).orEmpty().toSet())
        }

        fun applications(context: Context): List<Map<String, String>> {
            val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            val pm = context.packageManager
            return pm.queryIntentActivities(intent, 0)
                .filter { it.activityInfo.packageName != context.packageName }
                .distinctBy { it.activityInfo.packageName }
                .map { mapOf("id" to it.activityInfo.packageName, "name" to it.loadLabel(pm).toString()) }
                .sortedBy { it.getValue("name").lowercase() }
        }
    }

    fun save(context: Context) {
        check(context.getSharedPreferences("app-routing", Context.MODE_PRIVATE).edit()
            .putBoolean("direct", direct).putStringSet("packages", exceptions.toSet()).commit())
    }

    fun configure(builder: VpnService.Builder, ownPackage: String) {
        var count = 0
        if (!direct) builder.addDisallowedApplication(ownPackage)
        for (id in exceptions - ownPackage) {
            try {
                if (direct) builder.addAllowedApplication(id) else builder.addDisallowedApplication(id)
                count++
            } catch (_: PackageManager.NameNotFoundException) {
                // Keep the saved exception if the app is later installed again.
            }
        }
        if (direct && count == 0) {
            // An empty Android allowlist means every app. Leave both default routes on the physical network.
            builder.addDisallowedApplication(ownPackage)
            builder.allowFamily(OsConstants.AF_INET6)
        } else {
            builder.addRoute("0.0.0.0", 0).addDnsServer("198.18.0.2")
        }
    }
}
