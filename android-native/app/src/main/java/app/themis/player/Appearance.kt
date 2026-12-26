package app.themis.player

// Bundle185 (Excel Dec 26: "Search bar isnt glass?"): Android
// Appearance, parity with iOS Glass/Classic. Android keeps its
// OWN B/W design -- no Material You/dynamic colour, outline
// Kubai icons, docked tab bar -- Glass only changes chrome
// surfaces (search fields, tab bar, miniplayer, composer,
// chips/toggles, sheets/dialogs/menus) from solid to a
// translucent tint with a white hairline border. Classic is
// the previous solid look, pixel for pixel.
//
// No backdrop blur: there is no haze/backdrop library in the
// build and Compose Modifier.blur blurs a surface's own
// content, not what is behind it, so faking blur would blur
// the text. Glass = alpha + lightened tint + border, which
// also keeps it cheap on low-end phones and identical on
// every API level. No stacked translucency: alphas stay high
// (>= 0.55 fields, >= 0.86 tab/miniplayer, >= 0.92 sheets)
// so white/dim text keeps its contrast over artwork.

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

/** Shared, persisted Appearance state. One truth for every
 *  chrome surface; reading [glass] inside a composable
 *  recomposes it when the Settings toggle flips. Default is
 *  Glass (iOS parity; Excel expected the search bar glass). */
object ThemisAppearance {
    var glass by mutableStateOf(true)
        private set

    fun init(ctx: Context) {
        glass = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
            .getString("appearance", "glass") != "classic"
    }

    fun set(ctx: Context, glass: Boolean) {
        this.glass = glass
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
            .edit()
            .putString("appearance", if (glass) "glass" else "classic")
            .apply()
    }

    /** Fill for a chrome surface: Classic returns [classic]
     *  untouched; Glass lightens it toward white by [lighten]
     *  and drops it to [alpha] so content shows through. */
    fun fill(classic: Color, alpha: Float = 0.78f,
             lighten: Float = 0.16f): Color {
        if (!glass) return classic
        fun ch(c: Float) = c + (1f - c) * lighten
        return Color(ch(classic.red), ch(classic.green),
            ch(classic.blue), alpha)
    }

    /** Sheets/dialogs/menus: only lightly translucent -- they
     *  sit over a dark scrim and carry dense text. */
    fun sheetFill(classic: Color): Color =
        fill(classic, alpha = 0.92f, lighten = 0.08f)

    /** Hairline that sells the glass edge. Transparent in
     *  Classic unless the surface already had a border. */
    fun borderColor(classic: Color = Color.Transparent): Color =
        if (glass) Color.White.copy(alpha = 0.16f) else classic
}

/** Background + glass hairline for a shaped chrome surface.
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

/** For controls that are bare in Classic (no fill at all):
 *  Glass adds a faint tint + hairline, Classic stays bare. */
fun Modifier.glassOnlySurface(shape: Shape): Modifier = this
    .background(
        if (ThemisAppearance.glass) Color.White.copy(alpha = 0.08f)
        else Color.Transparent)
    .border(1.dp, ThemisAppearance.borderColor(), shape)

/** Outlined field in the Appearance: translucent tinted
 *  container + white hairline in Glass, the previous
 *  transparent container + outline in Classic. Used by every
 *  note/share/send/import/name search field so none of them
 *  stays flat while the Search tab is glass. */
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
    val glass = ThemisAppearance.glass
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
