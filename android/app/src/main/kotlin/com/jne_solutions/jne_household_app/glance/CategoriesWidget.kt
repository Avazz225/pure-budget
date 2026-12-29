package com.jne_solutions.jne_household_app.glance

import android.content.Context
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.ColorFilter
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.LinearProgressIndicator
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.color.ColorProvider
import androidx.glance.currentState
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.jne_solutions.jne_household_app.MainActivity
import com.jne_solutions.jne_household_app.R
import es.antonborri.home_widget.HomeWidgetGlanceState
import es.antonborri.home_widget.HomeWidgetGlanceStateDefinition
import es.antonborri.home_widget.actionStartActivity

class CategoriesWidget : GlanceAppWidget() {

    /** Needed for Updating */
    override val stateDefinition = HomeWidgetGlanceStateDefinition()

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        provideContent { Content(context, WidgetData(currentState<HomeWidgetGlanceState>().preferences)) }
    }

    @Composable
    private fun Content(context: Context, data: WidgetData) {
        LazyColumn(
            modifier = GlanceModifier
                .fillMaxSize()
                .cornerRadius(24.dp)
                .background(ColorProvider(R.color.widget_bg))
                .padding(vertical = 6.dp)
        ) {
            item { Header(context, data.total) }
            items(data.categories) { CategoryRow(context, it) }
        }
    }

    @Composable
    private fun Header(context: Context, total: Total) {
        Row(
            modifier = GlanceModifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 6.dp)
                .clickable(actionStartActivity<MainActivity>(context)),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                total.label,
                maxLines = 1,
                style = TextStyle(color = ColorProvider(R.color.widget_mute), fontSize = 13.sp),
                modifier = GlanceModifier.defaultWeight()
            )
            Text(
                total.amount,
                maxLines = 1,
                style = TextStyle(
                    color = ColorProvider(if (total.over) R.color.widget_danger else R.color.widget_text),
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold
                )
            )
        }
    }

    @Composable
    private fun CategoryRow(context: Context, category: Category) {
        val amountColor = ColorProvider(if (category.over) R.color.widget_danger else R.color.widget_text)
        Row(
            modifier = GlanceModifier
                .fillMaxWidth()
                .padding(start = 12.dp, end = 4.dp, top = 2.dp, bottom = 2.dp)
                .clickable(actionStartActivity<MainActivity>(context)),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = GlanceModifier
                    .size(36.dp)
                    .cornerRadius(11.dp)
                    .background(
                        ColorProvider(
                            day = mix(Color.White, category.color, .15f),
                            night = mix(Color(0xFF1A1E21), category.color, .3f)
                        )
                    ),
                contentAlignment = Alignment.Center
            ) {
                Image(
                    provider = ImageProvider(categoryIcon(category.icon)),
                    contentDescription = null,
                    colorFilter = ColorFilter.tint(
                        ColorProvider(
                            day = mix(Color(0xFF1E262C), category.color, .88f),
                            night = mix(Color.White, category.color, .45f)
                        )
                    ),
                    modifier = GlanceModifier.size(20.dp)
                )
            }
            Spacer(GlanceModifier.width(10.dp))
            Column(modifier = GlanceModifier.defaultWeight().padding(vertical = 4.dp)) {
                Row(modifier = GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        category.name,
                        maxLines = 1,
                        style = TextStyle(color = ColorProvider(R.color.widget_text), fontSize = 14.sp, fontWeight = FontWeight.Medium),
                        modifier = GlanceModifier.defaultWeight()
                    )
                    if (category.over) {
                        Image(
                            provider = ImageProvider(R.drawable.widget_error),
                            contentDescription = null,
                            colorFilter = ColorFilter.tint(amountColor),
                            modifier = GlanceModifier.size(14.dp)
                        )
                        Spacer(GlanceModifier.width(3.dp))
                    }
                    Text(
                        category.amount,
                        maxLines = 1,
                        style = TextStyle(color = amountColor, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                    )
                }
                Spacer(GlanceModifier.height(4.dp))
                LinearProgressIndicator(
                    progress = category.percent / 100f,
                    modifier = GlanceModifier.fillMaxWidth().height(5.dp).cornerRadius(3.dp),
                    color = if (category.over) amountColor else ColorProvider(category.color),
                    backgroundColor = ColorProvider(R.color.widget_track)
                )
                Spacer(GlanceModifier.height(2.dp))
                Text(
                    category.detail,
                    maxLines = 1,
                    style = TextStyle(color = ColorProvider(R.color.widget_mute), fontSize = 11.sp)
                )
            }
            if (category.fixedOnly) {
                Spacer(GlanceModifier.width(12.dp))
            } else {
                Box(
                    modifier = GlanceModifier
                        .size(48.dp)
                        .clickable(
                            actionStartActivity<MainActivity>(
                                context,
                                Uri.parse("PureBudget://addExpense?categoryId=${category.id}")
                            )
                        ),
                    contentAlignment = Alignment.Center
                ) {
                    Image(
                        provider = ImageProvider(R.drawable.widget_add),
                        contentDescription = category.addText,
                        colorFilter = ColorFilter.tint(ColorProvider(R.color.widget_accent)),
                        modifier = GlanceModifier.size(24.dp)
                    )
                }
            }
        }
    }

    private fun mix(from: Color, to: Color, amount: Float) = Color(
        red = from.red + (to.red - from.red) * amount,
        green = from.green + (to.green - from.green) * amount,
        blue = from.blue + (to.blue - from.blue) * amount
    )
}
