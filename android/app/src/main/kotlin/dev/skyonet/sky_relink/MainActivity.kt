package dev.skyonet.sky_relink

import android.app.Activity
import android.net.VpnService
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
    private var permissionResult: MethodChannel.Result? = null
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 417) {
            permissionResult?.success(resultCode == Activity.RESULT_OK)
            permissionResult = null
        }
    }
    override fun onDestroy() {
        permissionResult?.success(false)
        permissionResult = null
        super.onDestroy()
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "dev.skyonet.sky_relink/vpn").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "probe" -> {
                        val active = RelinkVpnService.status
                        if (active.phase == "connected" && active.id == call.argument<String>("id")) RelinkVpnService.probeRequests.incrementAndGet()
                        result.success(null)
                    }
                    "forget" -> {
                        VpnShortcutStore.forget(this, call.argument<List<String>>("ids").orEmpty())
                        RelinkVpnService.tileChanged?.invoke()
                        result.success(null)
                    }
                    "prepare" -> {
                        val consent = VpnService.prepare(this)
                        if (consent == null) result.success(true)
                        else if (permissionResult != null) result.error("busy", null, null)
                        else { permissionResult = result; startActivityForResult(consent, 417) }
                    }
                    "status" -> {
                        val s = RelinkVpnService.status
                        result.success(mapOf("phase" to s.phase, "id" to s.id, "error" to s.error,
                            "health" to s.health?.code, "delay" to s.health?.delay, "checkedAt" to s.health?.time,
                            "rx" to (android.net.TrafficStats.getUidRxBytes(android.os.Process.myUid()) - RelinkVpnService.initialRx).coerceAtLeast(0),
                            "tx" to (android.net.TrafficStats.getUidTxBytes(android.os.Process.myUid()) - RelinkVpnService.initialTx).coerceAtLeast(0)))
                    }
                    "start" -> {
                        check(VpnService.prepare(this) == null)
                        check(RelinkVpnService.status.phase in listOf("idle", "error"))
                        val request = VpnRequest(call.argument<String>("id")!!, call.argument<String>("config")!!,
                            call.argument<String>("naive"), call.argument<String>("title")!!, call.argument<String>("stop")!!, call.argument<String>("host")!!)
                        RelinkVpnService.start(this, request)
                        result.success(null)
                    }
                    "stop" -> {
                        if (RelinkVpnService.status.phase in listOf("connected", "starting", "recovering")) {
                            startService(Intent(this, RelinkVpnService::class.java).setAction(RelinkVpnService.STOP))
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("vpn", e.javaClass.simpleName, null) }
        }
        MethodChannel(messenger, "dev.skyonet.sky_relink/app_routing", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, reply ->
            try {
                when (call.method) {
                    "load" -> {
                        val rules = AppRouting.read(this)
                        reply.success(mapOf("direct" to rules.direct, "packages" to rules.exceptions.toList(),
                            "applications" to AppRouting.applications(this)))
                    }
                    "save" -> {
                        AppRouting(call.argument<Boolean>("direct")!!, call.argument<List<String>>("packages")!!.toSet()).save(this)
                        reply.success(null)
                    }
                    else -> reply.notImplemented()
                }
            } catch (_: Exception) { reply.error("app_routing", null, null) }
        }
        MethodChannel(messenger, "dev.skyonet.sky_relink/profile_storage",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "directory" -> result.success(noBackupFilesDir.absolutePath)
                    "protect", "unprotect" -> {
                        val bytes = call.arguments as ByteArray
                        result.success(if (call.method == "protect") VpnShortcutStore.protect(bytes)
                            else VpnShortcutStore.unprotect(bytes))
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("storage_failure", e.javaClass.simpleName, null)
            }
        }
    }

}
