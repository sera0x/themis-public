package app.themis.player

// Bundle191 (Excel override, restore 185 era): Android 0.5.31
// had NO PoToken mint (added bundle189, 310b156). The mint is
// removed and the era resolver restored exact. This stub stays
// only because the push path cannot delete files; nothing
// calls it and it mints nothing.
object PoTokenProvider {
    fun clear() {}
}
