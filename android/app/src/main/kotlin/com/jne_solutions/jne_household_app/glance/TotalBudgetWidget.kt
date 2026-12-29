package com.jne_solutions.jne_household_app.glance

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.LinearProgressIndicator
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.currentState
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.jne_solutions.jne_household_app.MainActivity
import com.jne_solutions.jne_household_app.R
import es.antonborri.home_widget.HomeWidgetGlanceState
import es.antonborri.home_widget.HomeWidgetGlanceStateDefinition
import es.antonborri.home_widget.actionStartActivity

class TotalBudgetWidget : GlanceAppWidget() {

    /** Needed for Updating */
    override val stateDefinition = HomeWidgetGlanceStateDefinition()

    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        provideContent { Content(context, currentState<HomeWidgetGlanceState>()) }
    }

    @Composable
    private fun Content(context: Context, state: HomeWidgetGlanceState) {
        val total = WidgetData(state.preferences).total
        val opacity = state.preferences.getInt("backgroundOpacity", 255)
        val background = Color(context.getColor(R.color.widget_bg)).copy(alpha = opacity / 255f)
        val height = LocalSize.current.height
        val mute = TextStyle(color = ColorProvider(R.color.widget_mute), fontSize = 13.sp)

        Column(
            modifier = GlanceModifier
                .fillMaxSize()
                .cornerRadius(24.dp)
                .background(ColorProvider(background))
                .padding(horizontal = 16.dp, vertical = 4.dp)
                .clickable(actionStartActivity<MainActivity>(context)),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(total.label, maxLines = 1, style = mute)
            Text(
                total.amount,
                maxLines = 1,
                style = TextStyle(
                    color = ColorProvider(if (total.over) R.color.widget_danger else R.color.widget_text),
                    fontSize = if (height < 80.dp) 22.sp else 30.sp,
                    fontWeight = FontWeight.Bold
                )
            )
            if (total.percent != null && height >= 100.dp) {
                Spacer(GlanceModifier.height(6.dp))
                LinearProgressIndicator(
                    progress = total.percent / 100f,
                    modifier = GlanceModifier.fillMaxWidth().height(6.dp).cornerRadius(3.dp),
                    color = ColorProvider(if (total.over) R.color.widget_danger else R.color.widget_accent),
                    backgroundColor = ColorProvider(R.color.widget_track)
                )
                Spacer(GlanceModifier.height(4.dp))
            }
            if (height >= 80.dp) Text(total.detail, maxLines = 1, style = mute)
        }
    }
}
