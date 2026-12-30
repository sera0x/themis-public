package app.themis.player

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/**
 * Reachability, iOS Connectivity (DownloadsView.swift) exact shape:
 * NWPathMonitor -> isOffline = path.status != .satisfied,
 * isExpensive = path.isExpensive (cellular/hotspot),
 * isConstrained = path.isConstrained (system Low Data Mode),
 * and an offline -> online transition signal so playback/downloads
 * that gave up offline can resume by themselves.
 *
 * Android mapping: default-network callback (ACCESS_NETWORK_STATE
 * already in the manifest). Satisfied = a default network carrying
 * NET_CAPABILITY_INTERNET (iOS .satisfied is "a usable path exists",
 * not VALIDATED captive-portal proof, so VALIDATED is not required).
 * Expensive = no NET_CAPABILITY_NOT_METERED. Constrained = system
 * Data Saver (restrictBackgroundStatus), the Android Low Data switch.
 * State is seeded synchronously on start() so a cold launch offline
 * shows the banner at once, never after a first failed request.
 */
object Connectivity {
    private val _isOffline = MutableStateFlow(false)
    val isOffline: StateFlow<Boolean> = _isOffline
    private val _isExpensive = MutableStateFlow(false)
    val isExpensive: StateFlow<Boolean> = _isExpensive
    private val _isConstrained = MutableStateFlow(false)
    val isConstrained: StateFlow<Boolean> = _isConstrained
    /** Bumps on every offline -> online transition only (iOS
     *  themisConnectivityRestored). Collectors compare values. */
    private val _restored = MutableStateFlow(0)
    val restored: StateFlow<Int> = _restored

    @Volatile private var started = false

    fun start(ctx: Context) {
        if (started) return
        started = true
        val cm = ctx.applicationContext
            .getSystemService(ConnectivityManager::class.java) ?: return
        fun publish(network: Network?) {
            val caps = network?.let { cm.getNetworkCapabilities(it) }
            val satisfied = caps?.hasCapability(
                NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
            val wasOffline = _isOffline.value
            _isOffline.value = !satisfied
            if (wasOffline && satisfied) _restored.value++
            _isExpensive.value = satisfied && caps?.hasCapability(
                NetworkCapabilities.NET_CAPABILITY_NOT_METERED) != true
            _isConstrained.value =
                cm.restrictBackgroundStatus ==
                    ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED
        }
        // Seed before registering: registerDefaultNetworkCallback also
        // fires onAvailable at once when a network exists, but never
        // fires when none does -- the offline cold launch is exactly
        // the case that must not wait.
        publish(cm.activeNetwork)
        runCatching {
            cm.registerDefaultNetworkCallback(
                object : ConnectivityManager.NetworkCallback() {
                    override fun onAvailable(network: Network) =
                        publish(network)
                    override fun onCapabilitiesChanged(
                        network: Network, caps: NetworkCapabilities,
                    ) = publish(network)
                    override fun onLost(network: Network) =
                        publish(cm.activeNetwork)
                    override fun onUnavailable() = publish(null)
                })
        }
    }
}
