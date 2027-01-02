package org.eimg.mboard.ui

import android.content.Context
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.LinearLayout
import androidx.core.widget.doAfterTextChanged
import org.eimg.mboard.R

internal class SearchBar(context: Context, prompt: String) : LinearLayout(context) {
    val search = EditText(context).apply {
        hint = prompt
        setSingleLine()
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        imeOptions = EditorInfo.IME_ACTION_SEARCH or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or
            EditorInfo.IME_FLAG_NO_EXTRACT_UI
        importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
        isSaveEnabled = false
        background = null
        textSize = 16f
        setTextColor(context.colors.ink)
        setHintTextColor(context.colors.placeholder())
        setPaddingRelative(context.dp(14), context.dp(10), context.dp(4), context.dp(10))
        setCompoundDrawablesRelativeWithIntrinsicBounds(
            context.getDrawable(R.drawable.ic_search)?.mutate()?.apply { setTint(context.colors.muted) }, null, null, null)
        compoundDrawablePadding = context.dp(8)
        setOnEditorActionListener { _, _, _ ->
            clearFocus()
            context.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(windowToken, 0)
            true
        }
    }
    private val clear = context.iconButton(R.drawable.ic_close, "Clear search") { search.text.clear() }
    init {
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = context.dp(48)
        background = context.tile(context.colors.card, 24)
        weighted(search)
        addView(clear, context.dp(48), context.dp(48))
        clear.visibility = View.GONE
        search.doAfterTextChanged { clear.visibility = if (it.isNullOrEmpty()) View.GONE else View.VISIBLE }
    }
}
