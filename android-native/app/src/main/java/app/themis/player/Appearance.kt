package app.themis.player

// 0.5.56 (Excel, latest explicit: NO glass on Android --
// distinguish the apps): every chrome surface is SOLID.
// The bundle185-204 Glass/Classic appearance is removed:
// ... menus, miniplayer pill, sheets, dialogs, search
// fields, tab bar -- all opaque fills, no translucency,
// no frost, no hairline-over-art. The object below keeps
// the old call-site names so surfaces compile unchanged,
// but every fill now returns its solid colour untouched
// and the persisted "appearance" pref is ignored.

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.dp

/** Solid-only appearance (0.5.56, no glass on Android).
 *  [glass] is permanently false; there is no Settings
 *  toggle any more. */
object ThemisAppearance {
    var glass by mutableStateOf(false)
        private set

    fun init(ctx: Context) {
        // Solid always; a stored "glass" pref from an older
        // build must not resurrect translucency.
        glass = false
    }

    fun set(ctx: Context, glass: Boolean) {
        this.glass = false
    }

    /** Fill for a chrome surface: solid, always. The
     *  alpha/lighten params stay for call-site compatibility
     *  and are ignored (no glass). */
    fun fill(classic: Color, alpha: Float = 0.78f,
             lighten: Float = 0.16f): Color = classic

    /** Miniplayer pill: solid tint, no glass lighten/alpha. */
    fun miniFill188(classic: Color, alpha: Float = 0.86f,
                    lighten: Float = 0.10f): Color = classic

    /** No glass hairline on the miniplayer. */
    fun miniBorder188(): Color = Color.Transparent

    /** Sheets/dialogs: solid. */
    fun sheetFill(classic: Color): Color = classic

    /** ... menus: solid fill (was #1A1A1A at 0.82 glass). */
    fun menuFill(classic: Color): Color = classic

    /** No glass hairline on menus. */
    fun menuBorder(): Color = Color.Transparent

    /** Border for a chrome surface: its own solid border. */
    fun borderColor(classic: Color = Color.Transparent): Color =
        classic
}

/** Background + solid border for a shaped chrome surface.
 *  Callers keep their own clip; [classicBorder] preserves a
 *  border the surface already had in Classic. */
fun Modifier.themisSurface(
    shape: Shape,
    classic: Color,
    alpha: Float = 0.78f,
    lighten: Float = 0.16f,
    classicBorder: Color = Color.Transparent,
): Modifier = this
    .background(ThemisAppearance.fill(classic, alpha, lighten))
    .border(1.dp, ThemisAppearance.borderColor(classicBorder), shape)

/** For controls that are bare (no fill at all). */
fun Modifier.glassOnlySurface(shape: Shape): Modifier = this
    .background(Color.Transparent)
    .border(1.dp, ThemisAppearance.borderColor(), shape)

/** Outlined field: transparent container + solid outline
 *  (no glass). Used by note/share/send/import/name fields. */
@Composable
fun ThemisOutlinedTextField(
    value: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    label: @Composable (() -> Unit)? = null,
    placeholder: @Composable (() -> Unit)? = null,
    singleLine: Boolean = false,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
) {
    val glass = false // solid only, no glass (0.5.56)
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        modifier = modifier,
        label = label,
        placeholder = placeholder,
        singleLine = singleLine,
        keyboardOptions = keyboardOptions,
        keyboardActions = keyboardActions,
        colors = OutlinedTextFieldDefaults.colors(
            focusedTextColor = Color.White,
            unfocusedTextColor = Color.White,
            focusedContainerColor = if (glass)
                ThemisAppearance.fill(Color(0xFF1A1A1A),
                    alpha = 0.55f, lighten = 0.25f)
                else Color.Transparent,
            unfocusedContainerColor = if (glass)
                ThemisAppearance.fill(Color(0xFF1A1A1A),
                    alpha = 0.55f, lighten = 0.25f)
                else Color.Transparent,
            focusedBorderColor = Color.White,
            unfocusedBorderColor = if (glass)
                Color.White.copy(alpha = 0.18f)
                else Color(0xFF2C2C2C),
            focusedLabelColor = Color.White,
            unfocusedLabelColor = Color(0xFFAAAAAA),
            focusedPlaceholderColor = Color(0xFFAAAAAA),
            unfocusedPlaceholderColor = Color(0xFFAAAAAA),
            cursorColor = Color.White,
        ),
    )
}
