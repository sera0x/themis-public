package app.themis.player

// Lane A Dec30: queue reorder pure logic, extracted from
// QueueSheet so the swap maths is testable without a phone.
// The sheet owns gestures/animation; this owns "which swaps
// does this drag offset mean".

/** Result of evaluating one drag offset: the stepwise
 *  (from,to) swaps to apply in order (player queue +
 *  MediaController moveMediaItem each), where the dragged
 *  row ends up, and the residual finger offset after the
 *  swaps consumed whole neighbour heights. */
data class QueueDragResult(
    val swaps: List<Pair<Int, Int>>,
    val dragIndex: Int,
    val residualOffsetY: Float,
)

/**
 * While-loop swap evaluation (iOS List onMove feel): a fast
 * drag crosses many rows in one event. Swap when the finger
 * has crossed half of the neighbour it is entering; each
 * swap consumes that neighbour's full height from the
 * offset. Bounds: never above [firstMovableIndex] (the row
 * after the playing track -- history/current never move)
 * and never past [queueSize]-1.
 *
 * [heightAt] returns the measured height of the row at a
 * queue index (fallback handled by the caller).
 */
fun evaluateQueueDrag(
    dragIndex: Int,
    offsetY: Float,
    firstMovableIndex: Int,
    queueSize: Int,
    heightAt: (Int) -> Float,
): QueueDragResult {
    var from = dragIndex
    var offset = offsetY
    fun h(index: Int): Float = heightAt(index)
        .takeIf { it.isFinite() }?.coerceAtLeast(1f) ?: 1f
    val swaps = ArrayList<Pair<Int, Int>>()
    while (true) {
        val step = when {
            from < queueSize - 1 &&
                offset > h(from + 1) / 2f -> 1
            from > firstMovableIndex &&
                offset < -h(from - 1) / 2f -> -1
            else -> 0
        }
        if (step == 0) break
        val to = from + step
        swaps += from to to
        offset -= step * h(to)
        from = to
    }
    return QueueDragResult(swaps, from, offset)
}

/**
 * Unique stable LazyColumn key per queue occurrence.
 * Identity of the Track instance + occurrence count among
 * identical instances, so duplicate songs (same videoId,
 * distinct instances) and the same instance queued twice
 * both get distinct keys -- the old videoId+title key
 * collided and rows swapped identity mid-drag. Keys follow
 * the instance across reorders (occurrence only shifts
 * among identical instances, which are interchangeable).
 */
fun queueOccurrenceKeys(tracks: List<Track>): List<String> {
    val seen = mutableMapOf<Int, Int>()
    return tracks.map { t ->
        val idHash = System.identityHashCode(t)
        val occ = seen.getOrDefault(idHash, 0)
        seen[idHash] = occ + 1
        "${t.videoId ?: t.id}|$idHash|$occ"
    }
}
