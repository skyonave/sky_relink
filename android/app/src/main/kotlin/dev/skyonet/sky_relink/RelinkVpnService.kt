package dev.skyonet.sky_relink

import android.app.*
import android.content.Context
import android.content.Intent
import android.net.LocalServerSocket
import android.net.ConnectivityManager
import android.net.Network
import android.os.SystemClock
import org.json.JSONObject
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import android.system.StructPollfd
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

data class VpnRequest(val id: String, val config: String, val naive: String?, val title: String, val stopLabel: String, val host: String)
data class VpnStatus(val phase: String, val id: String? = null, val error: String? = null, val health: ProbeResult? = null)

class RelinkVpnService : VpnService() {
    companion object {
        @Volatile var tileChanged: (() -> Unit)? = null
        @Volatile var status = VpnStatus("idle")
            set(value) {
                val changed = field.phase != value.phase
                field = value
                if (changed) tileChanged?.invoke()
            }
        @Volatile var initialRx = 0L
        @Volatile var initialTx = 0L
        fun start(context: Context, request: VpnRequest, fromTile: Boolean = false) {
            check(status.phase in listOf("idle", "error") && VpnService.prepare(context) == null)
            pending = request
            status = VpnStatus("starting", request.id)
            val intent = Intent(context, RelinkVpnService::class.java).putExtra("fromTile", fromTile)
            try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
            } catch (e: Exception) {
                pending = null
                status = VpnStatus("error", error = "service")
                throw e
            }
        }
        private var pending: VpnRequest? = null
        val probeRequests = java.util.concurrent.atomic.AtomicLong()
        const val STOP = "dev.skyonet.sky_relink.STOP"
    }
    @Volatile private var stopping = false
    private val main = Handler(Looper.getMainLooper())
    private var worker: Thread? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            stopTunnel()
            return START_NOT_STICKY
        }
        val request = pending
        pending = null
        if (request == null || worker != null) {
            if (worker == null) stopSelf()
            return START_NOT_STICKY
        }
        try {
            val channel = "relink_vpn"
            val notification = if (Build.VERSION.SDK_INT >= 26) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(channel, "Sky Relink VPN", NotificationManager.IMPORTANCE_LOW))
                Notification.Builder(this, channel)
            } else Notification.Builder(this)
            val openApp = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val disconnect = PendingIntent.getService(this, 1, Intent(this, RelinkVpnService::class.java).setAction(STOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            startForeground(41, notification.setSmallIcon(android.R.drawable.ic_lock_lock)
                .setContentTitle("Sky Relink").setContentText(request.title).setOngoing(true)
                .setContentIntent(openApp).addAction(0, request.stopLabel, disconnect).build())
            initialRx = android.net.TrafficStats.getUidRxBytes(android.os.Process.myUid())
            initialTx = android.net.TrafficStats.getUidTxBytes(android.os.Process.myUid())
            stopping = false
            worker = thread(name = "Relink VPN") { runTunnel(request, startId, intent?.getBooleanExtra("fromTile", false) == true) }
        } catch (e: Exception) {
            status = VpnStatus("error", error = "service")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private val networks by lazy { getSystemService(ConnectivityManager::class.java) }

    private fun runTunnel(request: VpnRequest, startId: Int, fromTile: Boolean) {
        var device: ParcelFileDescriptor? = null
        var stage = "interface"
        try {
            val builder = Builder().setSession("Sky Relink").setMtu(1400).addAddress("198.18.0.1", 30)
            AppRouting.read(this).configure(builder, packageName)
            if (Build.VERSION.SDK_INT >= 29) builder.setMetered(false)
            device = builder.establish() ?: error("VPN permission revoked")
            val dir = File(noBackupFilesDir, "vpn-runtime").apply { mkdirs() }
            val probe = ProfileProbe(dir)
            var recovering = false
            var backoff = 1L
            while (!stopping) {
                val processes = mutableListOf<Process>()
                try {
                    val network = networks.activeNetwork
                    startEngines(request, device, dir, processes, probe, recovering || fromTile) { stage = it }
                    stage = "stopped"
                    if (!recovering && !stopping) {
                        if (!fromTile) VpnShortcutStore.save(this, request)
                        status = VpnStatus("connected", request.id)
                    }
                    monitor(request.id, network, probe, processes, recovering)
                    if (!stopping) {
                        recovering = true
                        status = status.copy(phase = "recovering")
                    }
                } catch (e: Exception) {
                    if (!recovering || stopping) throw e
                    val cause = if (e is java.net.UnknownHostException) "dns" else "unreachable"
                    status = VpnStatus("recovering", request.id, health = ProbeResult(cause))
                } finally {
                    for (proc in processes.asReversed()) {
                        if (Build.VERSION.SDK_INT >= 26) proc.destroyForcibly() else proc.destroy()
                        runCatching { proc.waitFor() }
                    }
                }
                if (!stopping) {
                    Thread.sleep(backoff * 1000)
                    backoff = (backoff * 2).coerceAtMost(30L)
                }
            }
        } catch (e: Exception) {
            if (!stopping) android.util.Log.w("RelinkVPN", "VPN stopped during " + stage + " (" + e.javaClass.simpleName + ")")
        } finally {
            device?.close()
            main.post {
                worker = null
                status = if (stopping) VpnStatus("idle") else VpnStatus("error", error = stage)
                if (stopping) stopSelf() else stopSelfResult(startId)
            }
        }
    }

    // The foreground service keeps monitoring even when Flutter is suspended.
    private fun monitor(id: String, initial: Network?, probe: ProfileProbe, processes: List<Process>, retry: Boolean) {
        var network = initial
        var restore = retry
        var checked = -1L
        var nextCheck = 0L
        while (!stopping) {
            check(processes.all { running(it) })
            val current = networks.activeNetwork
            if (current != network) {
                network = current
                restore = true
            }
            if (current == null) {
                if (status.health?.code != "offline") status = VpnStatus("recovering", id, health = ProbeResult("offline"))
                restore = true
            } else if (restore || checked != probeRequests.get() || SystemClock.elapsedRealtime() >= nextCheck) {
                checked = probeRequests.get()
                val result = probe.check()
                if (stopping) return
                if (networks.activeNetwork != current) continue
                status = VpnStatus(if (restore && result.code != "ok") "recovering" else "connected", id, health = result)
                if (restore && result.code != "ok") return
                restore = false
                nextCheck = SystemClock.elapsedRealtime() + 60_000
            }
            Thread.sleep(750)
        }
    }

    private fun startEngines(request: VpnRequest, device: ParcelFileDescriptor, dir: File, processes: MutableList<Process>,
                             probe: ProfileProbe, refreshAddress: Boolean, stage: (String) -> Unit) {
        val config = JSONObject(request.config).put("external-controller-unix", probe.socket.path)
        val naive = request.naive?.let { JSONObject(it) }
        if (refreshAddress) {
            val net = networks.activeNetwork ?: throw java.net.UnknownHostException()
            val resolved = net.getAllByName(request.host)
            val address = (resolved.firstOrNull { it is java.net.Inet4Address } ?: resolved.first()).hostAddress
            val proxy = config.getJSONArray("proxies").getJSONObject(0)
            if (naive != null) {
                naive.getJSONArray("outbounds").getJSONObject(0).put("server", address)
                val local = java.net.InetAddress.getByName("127.0.0.1")
                val port = java.net.ServerSocket(0, 1, local).use { it.localPort }
                naive.getJSONArray("inbounds").getJSONObject(0).put("listen_port", port)
                proxy.put("port", port)
            } else proxy.put("server", address)
        }
        if (naive != null) {
            stage("naive")
            val ready = CountDownLatch(1)
            val proc = launchCore(dir, "-", "libsingbox.so", listOf("run", "-D", dir.path, "-c", "stdin"), processes) {
                if (it.contains("tcp server started at") || it.contains("sing-box started")) ready.countDown()
            }
            proc.outputStream.bufferedWriter().use { it.write(naive.toString()) }
            awaitReady(proc, ready)
        }
        stage("core")
        val ready = CountDownLatch(1)
        val name = "relink-" + UUID.randomUUID()
        LocalServerSocket(name).use { socket ->
            val proc = launchCore(dir, name, "libmihomo.so", listOf("-d", dir.path, "-f", "-"), processes) {
                if (it.contains("Tun adapter listening at", ignoreCase = true)) ready.countDown()
            }
            val poll = StructPollfd().apply {
                fd = socket.fileDescriptor
                events = OsConstants.POLLIN.toShort()
            }
            check(Os.poll(arrayOf(poll), 5000) == 1)
            socket.accept().use { peer ->
                check(peer.peerCredentials.uid == android.os.Process.myUid())
                peer.setFileDescriptorsForSend(arrayOf(device.fileDescriptor))
                peer.outputStream.write(1)
            }
            proc.outputStream.bufferedWriter().use { it.write(config.toString()) }
            awaitReady(proc, ready)
        }
    }
    private fun launchCore(dir: File, socket: String, engine: String, args: List<String>, processes: MutableList<Process>,
                           onLine: (String) -> Unit): Process {
        val lib = applicationInfo.nativeLibraryDir
        val proc = ProcessBuilder(listOf("$lib/libtunexec.so", socket, "$lib/$engine") + args)
            .directory(dir).redirectErrorStream(true).start()
        processes.add(proc)
        thread(name = "Relink engine output", isDaemon = true) {
            runCatching { proc.inputStream.bufferedReader().useLines { lines -> lines.forEach(onLine) } }
        }
        return proc
    }
    private fun running(proc: Process) = try { proc.exitValue(); false } catch (_: IllegalThreadStateException) { true }
    private fun awaitReady(proc: Process, latch: CountDownLatch) {
        repeat(100) {
            check(!stopping && running(proc))
            if (latch.await(100, TimeUnit.MILLISECONDS)) return
        }
        error("VPN engine startup timeout")
    }
    private fun stopTunnel() {
        status = status.copy(phase = "stopping")
        stopping = true
        worker?.interrupt()
        if (worker == null) { status = VpnStatus("idle"); stopSelf() }
    }
    override fun onRevoke() { stopTunnel(); super.onRevoke() }
    override fun onDestroy() { stopping = true; worker?.interrupt(); super.onDestroy() }
}
