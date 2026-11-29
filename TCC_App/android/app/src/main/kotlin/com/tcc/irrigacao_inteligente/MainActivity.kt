package com.tcc.irrigacao_inteligente

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "irrigacao_inteligente/network"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openWifiSettings" -> {
                        startActivity(Intent(Settings.ACTION_WIFI_SETTINGS))
                        result.success(null)
                    }
                    "bindToWifi" -> result.success(bindProcessToWifi())
                    else -> result.notImplemented()
                }
            }
    }

    private fun bindProcessToWifi(): Boolean {
        val connectivity = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val isWifi = { network: android.net.Network ->
            connectivity.getNetworkCapabilities(network)
                ?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        }
        val wifiNetwork = connectivity.activeNetwork?.takeIf(isWifi)
            ?: connectivity.allNetworks.firstOrNull(isWifi)
            ?: return false
        return connectivity.bindProcessToNetwork(wifiNetwork)
    }

}
