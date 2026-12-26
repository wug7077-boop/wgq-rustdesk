package com.carriez.flutter_hbb

import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import ffi.FFI
import org.json.JSONObject
import java.net.Inet4Address

class MainApplication : Application() {
    internal val documentStorage by lazy { DocumentStorage(this) }

    @androidx.annotation.Keep
    fun rustDocumentStorage(request: String): String = documentStorage.request(request)

    private fun findNonVpnNetwork(cm: ConnectivityManager): Network? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return null
        }
        var bestNetwork: Network? = null
        var bestScore = -1
        for (network in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) continue
            if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) continue
            val score = when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> 3
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> 2
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> 1
                else -> 0
            }
            if (score > bestScore) {
                bestScore = score
                bestNetwork = network
            }
        }
        return bestNetwork
    }

    @androidx.annotation.Keep
    fun rustBindSocketBypassVpn(fd: Int): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || fd < 0) {
            return false
        }
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            val target = findNonVpnNetwork(cm) ?: return false
            // Must adopt (not fromFd, which dups) and always detach so Rust retains ownership of fd.
            val pfd = ParcelFileDescriptor.adoptFd(fd)
            try {
                target.bindSocket(pfd.fileDescriptor)
                true
            } finally {
                pfd.detachFd()
            }
        } catch (e: Throwable) {
            Log.d(TAG, "rustBindSocketBypassVpn failed for fd=$fd: ${e.message}")
            false
        }
    }

    @androidx.annotation.Keep
    fun rustDetectVpnStatus(): String {
        val obj = JSONObject()
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            var vpnActive = false
            var physIface = ""
            var physIp = ""
            if (cm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                for (network in cm.allNetworks) {
                    val caps = cm.getNetworkCapabilities(network) ?: continue
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                        vpnActive = true
                    }
                }
                val physical = findNonVpnNetwork(cm)
                if (physical != null) {
                    val lp = cm.getLinkProperties(physical)
                    physIface = lp?.interfaceName ?: ""
                    physIp = lp?.linkAddresses
                        ?.mapNotNull { it.address }
                        ?.firstOrNull { it is Inet4Address && !it.isLoopbackAddress }
                        ?.hostAddress ?: ""
                }
            }
            obj.put("tun_detected", vpnActive)
            obj.put("physical_iface", physIface)
            obj.put("physical_ip", physIp)
            obj.toString()
        } catch (e: Throwable) {
            obj.put("tun_detected", false)
            obj.put("physical_iface", "")
            obj.put("physical_ip", "")
            obj.toString()
        }
    }

    companion object {
        private const val TAG = "MainApplication"
    }

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "App start")
        FFI.onAppStart(applicationContext)
    }
}
