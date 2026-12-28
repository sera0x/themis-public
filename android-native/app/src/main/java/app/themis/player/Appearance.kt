package app.themis.player

// Bundle185 (Excel Dec 26: "Search bar isnt glass?"): Android
// Appearance, parity with iOS Glass/Classic. Android keeps its
// OWN B/W design -- no Material You/dynamic colour, outline
// Kubai icons, docked tab bar.
// Bundle192 (Excel pick, iOS parity): glass ONLY on the ...
// (dropdown) menus, no glass elsewhere. Bundle197 adds one
// exception: the capsule miniplayer (Dock alpha 0.55 +
// hairline in Glass, solid Dock in Classic, in
// MainActivity.MiniPlayer). Every other chrome
// surface -- search fields, tab bar, composer,
// chips/toggles, sheets/dialogs -- is solid in both modes;
// the Glass/Classic setting now only decides whether the
// ... menus are translucent glass or solid.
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

    /** Fill for a chrome surface. Bundle192: solid always --
     *  glass lives only on the ... menus ([menuFill]), so
     *  [classic] is returned untouched in both modes. The
     *  alpha/lighten params stay for call-site compatibility. */
    fun fill(classic: Color, alpha: Float = 0.78f,
             lighten: Float = 0.16f): Color = classic

    /** Bundle202 (Excel): build188 miniplayer pill exact.
     *  188 fill(): Glass lightens toward white by [lighten]
     *  and drops to [alpha]; Classic solid. Pill only. */
    fun miniFill188(classic: Color, alpha: Float = 0.86f,
                    lighten: Float = 0.10f): Color {
        if (!glass) return classic
        fun ch(c: Float) = c + (1f - c) * lighten
        return Color(ch(classic.red), ch(classic.green),
            ch(classic.blue), alpha)
    }

    /** 188 hairline: white 0.16 in Glass, transparent Classic. */
    fun miniBorder188(): Color =
        if (glass) Color.White.copy(alpha = 0.16f)
        else Color.Transparent

    /** Sheets/dialogs: solid (bundle192, no glass elsewhere). */
    fun sheetFill(classic: Color): Color = classic

    /** The one glass surface left (bundle192, iOS Liquid
     *  Glass only on ... parity). Bundle193 exact
     *  material: every ... menu -- dropdowns AND the
     *  track-actions sheet panel + its header row -- uses
     *  the SAME glass as the playlist-row/menuGlass
     *  material (iOS Theme.menuGlass: tint #1A1A1A at
     *  0.82 + white 0.08 hairline), not the old
     *  lightened-#242424-at-0.88 dropdown tint and not
     *  the actions sheet's black opaque solid. Classic
     *  keeps each surface's solid [classic] fill. Glass
     *  stays ...-menus only; sheets/dialogs/poster
     *  stages remain solid via [sheetFill]. */
    fun menuFill(classic: Color): Color {
        if (!glass) return classic
        return Color(0xFF1A1A1A).copy(alpha = 0.82f)
    }

    /** Hairline for the ... menu glass (iOS
     *  Theme.hairline/glassLine: white 0.08); none in
     *  Classic. */
    fun menuBorder(): Color =
        if (glass) Color.White.copy(alpha = 0.08f)
        else Color.Transparent

    /** Border for a chrome surface: the surface's own classic
     *  border, no glass hairline (bundle192). */
    fun borderColor(classic: Color = Color.Transparent): Color =
        classic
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

/** For controls that are bare (no fill at all): bare in
 *  both modes since bundle192 -- glass is ... menus only. */
fun Modifier.glassOnlySurface(shape: Shape): Modifier = this
    .background(Color.Transparent)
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
    // Bundle192: fields are solid -- glass is ... menus only.
    val glass = false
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
