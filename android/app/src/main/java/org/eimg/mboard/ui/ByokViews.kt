package org.eimg.mboard.ui

import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import androidx.core.view.WindowCompat
import androidx.core.widget.doAfterTextChanged
import org.eimg.mboard.R

/** Keep Pro forms and pickers in secure, non-floating windows with their own IME insets. */
internal fun ProSetup.proPage(title: String, body: View, searchBar: View? = null, trailing: View? = null): Dialog {
    val page = androidx.activity.ComponentDialog(this, R.style.AppTheme)
    page.setTitle(title)
    val window = requireNotNull(page.window)
    window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
    WindowCompat.setDecorFitsSystemWindows(window, false)
    window.statusBarColor = Color.TRANSPARENT
    window.navigationBarColor = Color.TRANSPARENT
    WindowCompat.getInsetsController(window, window.decorView).apply {
        isAppearanceLightStatusBars = !night
        isAppearanceLightNavigationBars = !night
    }
    val outer = column().apply {
        setBackgroundColor(colors.base)
        isFocusableInTouchMode = true
        edgeInsets(this)
        item(row().apply {
            setPaddingRelative(dp(8), dp(6), dp(16), dp(6))
            addView(iconButton(R.drawable.ic_back, "Back", colors.ink) { page.cancel() }, dp(48), dp(48))
            weighted(searchBar ?: label(title, if (trailing == null) 22f else 18f, colors.ink, true), gap = 8)
            if (trailing != null) addView(trailing, -2, -2)
        }, 0)
        addView(body, LinearLayout.LayoutParams(-1, 0, 1f).apply { gravity = Gravity.CENTER_HORIZONTAL })
    }
    page.setContentView(outer)
    window.setLayout(-1, -1)
    return page
}

internal fun EditText.dismissByokKeyboard() {
    clearFocus()
    context.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(windowToken, 0)
}

internal fun Context.byokFooter(text: String, color: Int = colors.muted) =
    label(text, 13f, color).apply {
        setPaddingRelative(dp(12), 0, dp(12), 0)
        setLineSpacing(dp(4).toFloat(), 1f)
    }

internal fun ProSetup.modelPicker(title: String, values: List<String>, selected: String,
    name: (String) -> String, choose: (String) -> Unit): Dialog {
    val search = EditText(this).apply {
        hint = "Search ${title.lowercase()}s"
        setSingleLine()
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        imeOptions = EditorInfo.IME_ACTION_SEARCH or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or
            EditorInfo.IME_FLAG_NO_EXTRACT_UI
        importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
        isSaveEnabled = false
        background = null
        textSize = 16f
        setTextColor(colors.ink)
        setHintTextColor(colors.placeholder())
        setPaddingRelative(dp(14), dp(10), dp(4), dp(10))
        setCompoundDrawablesRelativeWithIntrinsicBounds(
            getDrawable(R.drawable.ic_search)?.mutate()?.apply { setTint(colors.muted) }, null, null, null)
        compoundDrawablePadding = dp(8)
        setOnEditorActionListener { _, _, _ -> dismissByokKeyboard(); true }
    }
    val clear = iconButton(R.drawable.ic_close, "Clear search") { search.text.clear() }
    val bar = row().apply {
        minimumHeight = dp(48)
        background = tile(colors.card, 24)
        weighted(search)
        addView(clear, dp(48), dp(48))
    }
    val list = ListView(this).apply {
        background = tile(colors.card, 20)
        clipToOutline = true
        divider = android.graphics.drawable.ColorDrawable(colors.base)
        dividerHeight = dp(1)
    }
    val empty = label("No matching models", 16f, colors.muted).apply {
        gravity = Gravity.CENTER
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    val content = pageColumn().apply {
        setPadding(dp(16), dp(6), dp(16), dp(12))
        item(empty)
        addView(list, LinearLayout.LayoutParams(-1, 0, 1f))
    }
    list.emptyView = empty
    val page = proPage(title, content, bar)
    val names = values.associateWith(name)
    fun filter(query: String) {
        clear.visibility = if (search.text.isEmpty()) View.GONE else View.VISIBLE
        val matches = values.filter {
            it.contains(query, ignoreCase = true) || names.getValue(it).contains(query, ignoreCase = true)
        }
        list.adapter = object : ArrayAdapter<String>(this, android.R.layout.simple_list_item_1, matches) {
            override fun getView(position: Int, convertView: View?, parent: android.view.ViewGroup): View {
                val id = matches[position]
                val row = convertView as? TextView ?: label("", 16f).apply {
                    minimumHeight = dp(56)
                    setPaddingRelative(dp(16), dp(12), dp(16), dp(12))
                    compoundDrawablePadding = dp(10)
                }
                row.text = settingText(names.getValue(id), id)
                row.isSelected = id == selected
                val mark = if (row.isSelected) getDrawable(R.drawable.ic_check)
                    ?.mutate()?.apply { setTint(colors.accent) } else null
                row.setCompoundDrawablesRelativeWithIntrinsicBounds(null, null, mark, null)
                return row
            }
        }
    }
    filter("")
    search.doAfterTextChanged { filter(it.toString().trim()) }
    list.setOnItemClickListener { _, _, index, _ ->
        val id = list.getItemAtPosition(index) as String
        search.dismissByokKeyboard()
        page.dismiss()
        if (id != selected) choose(id)
    }
    return page
}
