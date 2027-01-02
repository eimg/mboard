package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Paint
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.*
import org.eimg.mboard.R
import org.eimg.mboard.engine.*
import java.util.concurrent.Executors

/** Parsing, glyph checks and ranking stay on a serial worker. */
private object EmojiData {
    val queue = Executors.newSingleThreadExecutor()
    private var cached: EmojiCatalog? = null
    fun load(context: Context): EmojiCatalog {
        cached?.let { return it }
        val paint = Paint().apply { textSize = 32f }
        val common = context.assets.open("language/Everyday.txt").bufferedReader().use { it.readLines() }
        return context.assets.open("language/Emoji.tsv").bufferedReader().useLines { rows ->
            EmojiCatalog(rows, common) { supportsEmoji(it, paint::hasGlyph) }.also { cached = it }
        }
    }
}

@SuppressLint("ViewConstructor")
internal class EmojiRow(context: Context, private val prefs: Prefs, private val select: (String) -> Boolean,
    private val variants: (List<Emoji>) -> Unit) : LinearLayout(context) {
    private var generation = 0
    private val main = Handler(Looper.getMainLooper())

    // Snapshot once per opening. Taps update history without moving the next target.
    fun refresh() {
        val version = ++generation
        val app = context.applicationContext
        EmojiData.queue.execute {
            val catalog = runCatching { EmojiData.load(app) }.getOrNull() ?: return@execute
            main.post {
                if (generation != version) return@post
                removeAllViews()
                for (emoji in catalog.typingRow(prefs.recentEmoji)) {
                    val choices = catalog.variants(emoji)
                    weighted(TextView(context).apply {
                        text = emoji.glyph
                        contentDescription = emoji.name
                        gravity = Gravity.CENTER
                        includeFontPadding = false
                        setSingleLine()
                        setAutoSizeTextTypeUniformWithConfiguration(14, 24, 1, android.util.TypedValue.COMPLEX_UNIT_DIP)
                        background = context.ripple(0)
                        setOnClickListener {
                            if (generation == version && select(emoji.glyph)) prefs.recordEmoji(emoji.glyph)
                        }
                        if (choices.isNotEmpty()) setOnLongClickListener {
                            if (generation == version) variants(choices)
                            true
                        }
                    }, height = -1)
                }
            }
        }
    }

    fun retire() {
        generation++
        removeAllViews()
    }
}

internal fun searchNumbers(context: Context, prefs: Prefs, height: Int) =
    prefs.numbers && height >= context.dp(Dimensions.SEARCH_RESULTS + 46 + 4 + 6 * 27)

@SuppressLint("ViewConstructor")
internal class EmojiPanel(
    context: Context, private val prefs: Prefs, private var my: Boolean, private val baseHeight: Int,
    private val select: (String) -> Boolean, private val close: () -> Unit, private val tick: (Boolean) -> Unit,
    private val deleteFromEditor: (repeating: Boolean) -> Boolean, private val initialVariants: List<Emoji> = emptyList(),
    emojiRowHeight: Int = 0
) : LinearLayout(context), TouchTarget {
    private var catalog: EmojiCatalog? = null
    private val query = EmojiQuery()
    private val resultsHeight = context.dp(Dimensions.SEARCH_RESULTS)
    private val searchHeight = with(resources.configuration) {
        if (!prefs.floating && Dimensions.tablet(screenWidthDp, screenHeightDp)) baseHeight - emojiRowHeight + resultsHeight else baseHeight
    }
    private var browsePosition = 0
    private var matchPosition = 0
    private var allMatches: List<Emoji> = emptyList()
    private var shift = Shift.OFF
    private var layer = Layer.LETTERS
    private var variants: List<Emoji> = initialVariants
    private var disposed = false
    private var searching = false
    private var keys: Keys? = null
    private var strip: LinearLayout? = null
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var generation = 0L
    private var deleteKey: KeyCap? = null
    private var recentRow: LinearLayout? = null

    init {
        orientation = VERTICAL
        setBackgroundColor(context.colors.base)
        loading("Opening emoji…")
        val version = generation
        val app = context.applicationContext
        EmojiData.queue.execute {
            val data = runCatching { EmojiData.load(app) }.getOrNull()
            main.post {
                if (generation == version) {
                    catalog = data
                    if (data == null || data.categories.isEmpty()) loading("No supported emoji found")
                    else browse()
                }
            }
        }
    }

    private fun loading(text: String) {
        removeAllViews()
        item(context.label(text).apply { gravity = Gravity.CENTER }, 16)
        item(context.action("Back to keyboard") { close() })
    }

    fun dispose() {
        disposed = true
        generation++
        keys?.retire()
        deleteKey?.retire()
        query.clear()
    }

    private fun insert(emoji: Emoji, fromRecent: Boolean = false) {
        if (!disposed && select(emoji.glyph)) {
            if (prefs.flag("rememberEmoji", true)) {
                prefs.recordEmoji(emoji.glyph)
                // Revealing the first recent here would push every grid target
                // down one row between taps. Show it on the next browse instead.
                if (!fromRecent && recentRow?.visibility == VISIBLE) updateRecents()
            }
            tick(false)
            if (searching) close()
            else if (variants.isNotEmpty()) back()
        }
    }

    private fun back() {
        if (initialVariants.isNotEmpty()) return close()
        if (variants.isNotEmpty()) {
            variants = emptyList()
            if (searching && allMatches.isEmpty()) search() else browse()
        } else if (allMatches.isNotEmpty()) {
            allMatches = emptyList()
            search()
        } else if (searching) {
            searching = false
            query.clear()
            browse()
        } else close()
    }

    private fun variantsOf(item: Emoji): Boolean {
        val options = catalog?.variants(item).orEmpty()
        if (options.isEmpty()) return false
        variants = options
        browse()
        return true
    }

    private fun resize(height: Int) {
        val params = layoutParams ?: return
        if (params.height > 0 && params.height != height) {
            params.height = height
            layoutParams = params
        }
    }

    private fun browse() {
        resize(baseHeight)
        val data = catalog ?: return
        generation++
        val variantsOpen = variants.isNotEmpty()
        keys?.retire()
        deleteKey?.retire()
        deleteKey = null
        recentRow = null
        keys = null
        strip = null
        removeAllViews()
        val browsing = !variantsOpen && allMatches.isEmpty()
        val heading = when {
            variantsOpen -> "Choose a variant"
            browsing -> data.categories.keys.first()
            else -> "Results for " + query.text
        }
        val title = context.label(heading, 16f, context.colors.ink, true).apply {
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        item(context.row().apply {
            addView(context.iconButton(R.drawable.ic_back, "Back") { back() }, context.dp(48), -1)
            weighted(title)
            if (browsing) addView(context.iconButton(R.drawable.ic_search, "Search emoji") {
                searching = true
                search()
            }, context.dp(48), -1)
            if (browsing) {
                val erase = KeyCap(context, Key("⌫", command = Command.DELETE, name = "Delete"),
                    this@EmojiPanel, prefs, false, context.colors, 18, KeyPopup(context), KeyMetrics(context, 18))
                deleteKey = erase
                addView(erase, context.dp(48), -1)
            }
        }, 0, height = context.dp(44))
        if (browsing && prefs.flag("rememberEmoji", true)) {
            recentRow = context.row().also { item(it, 0, height = context.dp(44)) }
            updateRecents()
        }
        var columns = (resources.displayMetrics.widthPixels / context.dp(46)).coerceIn(6, 12)
        val starts = mutableMapOf<String, Int>()
        // Keep category jumps on row boundaries without inflating offscreen buttons.
        fun cells(): List<Emoji?> = when {
            variantsOpen -> variants
            !browsing -> allMatches
            else -> buildList<Emoji?> {
                for ((name, group) in data.categories) {
                    while (size % columns != 0) add(null)
                    starts[name] = size
                    addAll(group)
                }
            }
        }
        var items = cells()
        val grid = object : GridView(context) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                if (context.tabletWindow || prefs.floating) {
                    val available = MeasureSpec.getSize(widthMeasureSpec)
                    val next = (available / context.dp(48)).coerceIn(6, 24)
                    if (next != columns) {
                        columns = next
                        numColumns = next
                        items = cells()
                        (adapter as BaseAdapter).notifyDataSetChanged()
                    }
                }
                super.onMeasure(widthMeasureSpec, heightMeasureSpec)
            }
        }.apply {
            numColumns = columns
            stretchMode = GridView.STRETCH_COLUMN_WIDTH
            adapter = object : BaseAdapter() {
                override fun getCount() = items.size
                override fun getItem(position: Int) = items[position]
                override fun getItemId(position: Int) = position.toLong()
                override fun areAllItemsEnabled() = false
                override fun isEnabled(position: Int) = items[position] != null
                override fun getView(i: Int, recycled: View?, parent: ViewGroup): View =
                    (recycled as? TextView ?: context.label("", 25f)).apply {
                        val emoji = items[i]
                        text = emoji?.glyph
                        contentDescription = emoji?.name
                        importantForAccessibility = if (emoji == null) View.IMPORTANT_FOR_ACCESSIBILITY_NO
                            else View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
                        gravity = Gravity.CENTER
                        layoutParams = AbsListView.LayoutParams(-1, context.dp(48))
                    }
            }
            setOnItemClickListener { _, _, pos, _ -> items[pos]?.let { insert(it) } }
            if (!variantsOpen) setOnItemLongClickListener { _, _, pos, _ ->
                items[pos]?.let(::variantsOf) == true
            }
        }
        addView(grid, LayoutParams(-1, 0, 1f))
        if (!variantsOpen) {
            val tabs = if (browsing) categoryTabs(data, starts, grid) else emptyMap()
            var active = ""
            // GridView uses setSelection to restore the first row in touch mode.
            grid.setSelection(if (browsing) browsePosition else matchPosition)
            grid.setOnScrollListener(object : AbsListView.OnScrollListener {
                override fun onScrollStateChanged(view: AbsListView, state: Int) = Unit
                override fun onScroll(view: AbsListView, first: Int, visible: Int, total: Int) {
                    if (visible == 0 || view.parent !== this@EmojiPanel) return
                    if (!browsing) {
                        matchPosition = first
                        return
                    }
                    browsePosition = first
                    val name = items[first]?.category ?: return
                    if (active == name) return
                    active = name
                    title.text = name
                    for ((label, tab) in tabs) {
                        tab.isSelected = label == name
                        tab.background = context.ripple(if (tab.isSelected) context.colors.soft else 0)
                    }
                }
            })
        }
    }

    private fun categoryTabs(data: EmojiCatalog, starts: Map<String, Int>, grid: GridView): Map<String, View> {
        val tabs = context.row()
        val icons = listOf("😀", "👋", "🐻", "🍔", "🚗", "⚽", "💡", "✅", "🏁")
        val buttons = data.categories.entries.mapIndexed { index, (name, group) ->
            val icon = group.firstOrNull { it.glyph == icons.getOrNull(index) } ?: group.first()
            val tab = context.label(icon.glyph, 19f).apply {
                gravity = Gravity.CENTER
                contentDescription = name
                setOnClickListener { grid.setSelection(starts.getValue(name)) }
            }
            tabs.weighted(tab, height = -1)
            name to tab
        }.toMap()
        item(tabs, 0, height = context.dp(44))
        return buttons
    }

    private fun updateRecents() {
        val row = recentRow ?: return
        val saved = catalog?.recent(prefs.recentEmoji) ?: return
        row.removeAllViews()
        // Keep the glyph under the finger stable for repeat taps within this row.
        for (emoji in saved) row.weighted(cell(emoji, fromRecent = true), height = -1)
        repeat(8 - saved.size) { row.weighted(View(context), height = -1) }
        row.visibility = if (saved.isEmpty()) GONE else VISIBLE
    }

    private fun cell(emoji: Emoji, fromRecent: Boolean = false) = context.label(emoji.glyph, 23f).apply {
        gravity = Gravity.CENTER
        contentDescription = emoji.name
        background = context.ripple(0)
        setOnClickListener { insert(emoji, fromRecent) }
        setOnLongClickListener { variantsOf(emoji) }
    }

    private fun search() {
        deleteKey?.retire()
        deleteKey = null
        recentRow = null
        resize(searchHeight)
        removeAllViews()
        strip = context.row().also { item(it, 0, height = resultsHeight) }
        keys = Keys(context, prefs, this).also { addView(it, LayoutParams(-1, 0, 1f)) }
        update()
    }

    private fun update() {
        val data = catalog ?: return
        val row = strip ?: return
        val current = query.text
        val token = ++generation
        val numbers = searchNumbers(context, prefs, searchHeight)
        keys?.render(Layout(my, layer, shift, FieldRules(), numbers, "Done", myanmarDigits = prefs.myanmarDigits,
            paliSanskrit = prefs.paliSanskrit),
            heightLimit = searchHeight - resultsHeight)
        keys?.toolbar(listOf(
            Tool("", "Back to emoji", icon = R.drawable.ic_back) { back() },
            Tool(current, if (current.isEmpty()) "Clear emoji search" else "Clear emoji search, $current",
                4f, placeholder = "Search emoji") { query.clear(); update() },
            Tool("", "Close emoji", icon = R.drawable.ic_close) { close() }
        ))
        row.removeAllViews()
        EmojiData.queue.execute {
            if (generation != token) return@execute
            val matches = if (current.isBlank()) data.categories.values.first().take(24)
                else data.search(current)
            main.post {
                if (generation == token) {
                    if (matches.isEmpty()) {
                        row.addView(context.label("   No matches", 15f))
                        return@post
                    }
                    val preview = context.row()
                    for (emoji in matches.take(24)) preview.addView(cell(emoji), context.dp(48), -1)
                    row.weighted(HorizontalScrollView(context).apply { addView(preview) }, height = -1)
                    if (matches.size > 24) {
                        row.addView(context.label("All (${matches.size})", 14f, context.colors.accent, true).apply {
                            contentDescription = "Show all ${matches.size} results"
                            gravity = Gravity.CENTER
                            background = context.ripple(context.colors.soft)
                            setPadding(context.dp(10), 0, context.dp(10), 0)
                            setOnClickListener {
                                if (generation == token && !disposed) {
                                    allMatches = matches
                                    matchPosition = 0
                                    browse()
                                }
                            }
                        }, LayoutParams(-2, -1))
                    }
                }
            }
        }
    }

    override fun accept(key: Key, alternate: String?, repeating: Boolean) {
        if (disposed || variants.isNotEmpty()) return
        if (!searching) {
            if (key.command == Command.DELETE && !deleteFromEditor(repeating)) deleteKey?.cancelTouch()
            return
        }
        if (alternate == null) tick(false)
        when (key.command) {
            Command.TYPE -> {
                query.input(alternate ?: key.label, prefs.correctAA, literal = layer != Layer.LETTERS)
                shift = Shift.OFF
            }
            Command.DELETE -> query.erase()
            Command.SPACE -> query.input(" ", false)
            Command.SHIFT -> shift = if (shift == Shift.OFF) Shift.ONCE else Shift.OFF
            Command.SYMBOLS -> layer = Layer.SYMBOLS
            Command.LETTERS -> layer = Layer.LETTERS
            Command.NUMPAD -> {
                query.seal()
                shift = Shift.OFF
                layer = Layer.NUMPAD
            }
            Command.DIGITS -> prefs.myanmarDigits = !prefs.myanmarDigits
            Command.MORE -> layer = if (layer == Layer.MORE) Layer.SYMBOLS else Layer.MORE
            Command.LANGUAGE -> return switchLanguage()
            Command.ENTER -> return close()
        }
        update()
    }
    override val languages = listOf(TypingLanguage.Burmese, TypingLanguage.English)
    override val currentLanguage get() = TypingLanguage(my)
    override fun switchLanguage(destination: TypingLanguage) {
        if (disposed || !searching || layer == Layer.NUMPAD ||
            destination == currentLanguage || destination !in languages) return
        my = destination.my
        shift = Shift.OFF
        layer = Layer.LETTERS
        query.seal()
        update()
    }
    override fun feedback(alternate: Boolean) = tick(alternate)
    override fun openEmoji() { if (!disposed && searching) back() }
    override fun moveCursor(steps: Int) = Unit
}
