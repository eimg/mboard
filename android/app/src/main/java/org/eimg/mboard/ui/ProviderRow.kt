package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.SecureFlagPolicy
import kotlinx.coroutines.launch
import org.eimg.mboard.R
import org.eimg.mboard.pro.ProClient
import org.eimg.mboard.pro.CompatibleAPI

@SuppressLint("ViewConstructor") // The picker requires the active ProSetup host.
internal class ProviderRow(private val host: ProSetup, saved: String?) : LinearLayout(host) {
    var selected: String = saved?.takeIf { it in ProClient.providers } ?: ProClient.providers.first()
        private set
    var onChange: () -> Unit = {}
    private val value = host.label(selected, 16f, host.colors.accent)
    private var picker: ComposeView? = null

    init {
        with(host) {
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(56)
            setPaddingRelative(dp(16), dp(10), dp(16), dp(10))
            background = ripple(0, 0)
            isFocusable = true
            contentDescription = "Provider, $selected"
            addView(label("Provider"), -2, -2)
            value.gravity = Gravity.END
            weighted(value, gap = 8)
            addView(ImageView(host).apply {
                setImageResource(R.drawable.ic_down)
                setColorFilter(colors.accent)
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, LayoutParams(dp(20), dp(20)).apply { marginStart = dp(8) })
        }
    }

    // Update the name, invalidate the test and clear input in the same main-thread turn.
    fun select(name: String) {
        if (name == selected || name !in ProClient.providers) return
        selected = name
        value.text = name
        contentDescription = "Provider, $name"
        onChange()
    }

    fun showChoices() {
        if (picker != null) return
        fun close() {
            picker?.let { removeView(it) }
            picker = null
        }
        val sheet = host.material { ProviderSheet(selected, ::close, ::select) }
        picker = sheet
        addView(sheet, 0, 0)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ProviderSheet(current: String, close: () -> Unit, choose: (String) -> Unit) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    val scheme = MaterialTheme.colorScheme
    var choosing by remember { mutableStateOf(false) }
    ModalBottomSheet(
        onDismissRequest = close, sheetState = state, containerColor = scheme.surfaceContainerHigh,
        properties = ModalBottomSheetProperties(securePolicy = SecureFlagPolicy.SecureOn)
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)
            .padding(bottom = 16.dp).selectableGroup()) {
            Text("Select Provider", Modifier.padding(start = 16.dp, bottom = 12.dp),
                style = MaterialTheme.typography.titleLarge)
            for (provider in ProClient.providers) {
                if (provider == ProClient.providers.first() || provider == CompatibleAPI.NAME) {
                    Text(if (provider == CompatibleAPI.NAME) "Custom endpoint · direct connection"
                         else "Dedicated providers · via MBoard",
                        Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                        style = MaterialTheme.typography.labelLarge, color = scheme.onSurfaceVariant)
                }
                val checked = provider == current
                Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clip(RoundedCornerShape(16.dp))
                    .background(if (checked) scheme.secondaryContainer else scheme.surfaceContainerHigh)
                    .selectable(selected = checked, role = Role.RadioButton, enabled = !choosing) {
                        choosing = true
                        choose(provider)
                        scope.launch { state.hide() }.invokeOnCompletion { close() }
                    }.padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(provider, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge,
                        color = if (checked) scheme.onSecondaryContainer else scheme.onSurface)
                    if (checked) Icon(painterResource(R.drawable.ic_check), null, tint = scheme.primary)
                }
            }
        }
    }
}
