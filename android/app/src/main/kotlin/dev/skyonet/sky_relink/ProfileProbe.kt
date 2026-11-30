package dev.skyonet.sky_relink

import android.net.LocalSocket
import android.net.LocalSocketAddress
import org.json.JSONObject
import java.io.File
import java.net.URLEncoder

data class ProbeResult(val code: String, val delay: Int? = null, val time: Long = System.currentTimeMillis())

internal class ProfileProbe(dir: File) {
    val socket = File(dir, "health.sock")

    fun check(): ProbeResult {
        var last = ProbeResult("unreachable")
        for (target in listOf("https://connectivitycheck.gstatic.com/generate_204", "https://cp.cloudflare.com/generate_204")) {
            if (Thread.currentThread().isInterrupted) throw InterruptedException()
            last = request(target)
            if (last.code == "ok") break
        }
        return last
    }

    private fun query(path: String): Pair<Int?, JSONObject> = LocalSocket().use { client ->
        client.connect(LocalSocketAddress(socket.path, LocalSocketAddress.Namespace.FILESYSTEM))
        client.soTimeout = 4500
        client.outputStream.write("GET $path HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\n\r\n".toByteArray())
        val lines = client.inputStream.bufferedReader()
        val status = lines.readLine().orEmpty().split(' ').getOrNull(1)?.toIntOrNull()
        while (!lines.readLine().isNullOrEmpty()) { }
        status to JSONObject(lines.readText())
    }

    private fun request(target: String): ProbeResult = try {
        val path = "/proxies/Relink/delay?timeout=3000&expected=204&url=" + URLEncoder.encode(target, "UTF-8")
        val (status, data) = query(path)
        if (status == 200 && data.has("delay")) {
            // The delay endpoint can return a time for an unexpected HTTP status.
            val state = query("/proxies/Relink").second.optJSONObject("extra")?.optJSONObject(target)
            if (state?.optBoolean("alive") == true) ProbeResult("ok", data.getInt("delay"))
            else ProbeResult("unreachable")
        } else {
            val error = data.optString("message").lowercase()
            ProbeResult(when {
                status == 504 || "timeout" in error || "deadline" in error -> "timeout"
                "refused" in error -> "refused"
                "no such host" in error -> "dns"
                else -> "unreachable"
            })
        }
    } catch (_: java.net.SocketTimeoutException) { ProbeResult("timeout") }
      catch (_: Exception) { ProbeResult("probeUnavailable") }
}
