package com.jne_solutions.jne_household_app.glance

import android.content.SharedPreferences
import androidx.compose.ui.graphics.Color
import com.jne_solutions.jne_household_app.parseJsonList

data class Category(
    val id: Int,
    val name: String,
    val icon: String,
    val color: Color,
    val amount: String,
    val detail: String,
    val percent: Int,
    val over: Boolean,
    val fixedOnly: Boolean,
    val addText: String
)

data class Total(
    val label: String,
    val amount: String,
    val detail: String,
    val percent: Int?,
    val over: Boolean
)

/**
 * The app saves finished texts. Right after an update only the data of the previous version is
 * there, so everything newer than 4.0 has a fallback.
 */
class WidgetData(private val data: SharedPreferences) {

    val total: Total
        get() = Total(
            label = text("totalLabel", text("totalConnector")),
            amount = text("totalAmount", money(text("fractionTotalBudget"))),
            detail = text("totalDetail", "${text("totalFrom")} ${money(text("totalBudget"))}"),
            percent = text("totalPercent").toIntOrNull(),
            over = text("totalOver") == "true"
        )

    val categories: List<Category>
        get() = try {
            parseJsonList(text("categoryList", "[]"), ::category)
        } catch (e: Exception) {
            emptyList()
        }

    private fun category(values: Map<String, Any?>): Category {
        fun string(key: String) = values[key] as? String
        fun int(key: String) = (values[key] as? Number)?.toInt()

        val spent = string("fraction").orEmpty()
        val total = string("total").orEmpty()
        return Category(
            id = int("id") ?: -1,
            name = string("name").orEmpty(),
            icon = string("icon").orEmpty(),
            color = Color(int("colorR") ?: 128, int("colorG") ?: 128, int("colorB") ?: 128),
            amount = string("amountText") ?: money(spent),
            detail = string("detailText") ?: "${text("totalFrom")} ${money(total)}",
            percent = int("percent") ?: percentOf(spent, total),
            over = values["over"] == true,
            fixedOnly = values["fixedOnly"] == true,
            addText = string("addText") ?: "+"
        )
    }

    private fun text(key: String, fallback: String = "") = data.getString(key, null) ?: fallback

    private fun money(value: String) = "$value ${text("currency")}"

    private fun percentOf(part: String, whole: String): Int {
        fun number(text: String) = text.replace(',', '.').toFloatOrNull() ?: 0f
        val total = number(whole)
        if (total <= 0f) return if (number(part) > 0f) 100 else 0
        return (number(part) / total * 100).toInt().coerceIn(0, 100)
    }
}
