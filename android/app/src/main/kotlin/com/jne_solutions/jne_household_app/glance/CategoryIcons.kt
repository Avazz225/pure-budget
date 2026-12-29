package com.jne_solutions.jne_household_app.glance

import com.jne_solutions.jne_household_app.R

/** Drawables for the keys in lib/design/category_icons.dart. */
fun categoryIcon(key: String): Int = when (key) {
    "basket" -> R.drawable.category_basket
    "cart" -> R.drawable.category_cart
    "bag" -> R.drawable.category_bag
    "restaurant" -> R.drawable.category_restaurant
    "cafe" -> R.drawable.category_cafe
    "bakery" -> R.drawable.category_bakery
    "home" -> R.drawable.category_home
    "bolt" -> R.drawable.category_bolt
    "water" -> R.drawable.category_water
    "heating" -> R.drawable.category_heating
    "wifi" -> R.drawable.category_wifi
    "phone" -> R.drawable.category_phone
    "subscriptions" -> R.drawable.category_subscriptions
    "tv" -> R.drawable.category_tv
    "insurance" -> R.drawable.category_insurance
    "bank" -> R.drawable.category_bank
    "savings" -> R.drawable.category_savings
    "payments" -> R.drawable.category_payments
    "receipt" -> R.drawable.category_receipt
    "car" -> R.drawable.category_car
    "fuel" -> R.drawable.category_fuel
    "bus" -> R.drawable.category_bus
    "train" -> R.drawable.category_train
    "bike" -> R.drawable.category_bike
    "flight" -> R.drawable.category_flight
    "hotel" -> R.drawable.category_hotel
    "ticket" -> R.drawable.category_ticket
    "games" -> R.drawable.category_games
    "music" -> R.drawable.category_music
    "movie" -> R.drawable.category_movie
    "sport" -> R.drawable.category_sport
    "outdoor" -> R.drawable.category_outdoor
    "book" -> R.drawable.category_book
    "school" -> R.drawable.category_school
    "work" -> R.drawable.category_work
    "health" -> R.drawable.category_health
    "pharmacy" -> R.drawable.category_pharmacy
    "care" -> R.drawable.category_care
    "hair" -> R.drawable.category_hair
    "clothes" -> R.drawable.category_clothes
    "child" -> R.drawable.category_child
    "family" -> R.drawable.category_family
    "pets" -> R.drawable.category_pets
    "gift" -> R.drawable.category_gift
    "party" -> R.drawable.category_party
    "charity" -> R.drawable.category_charity
    "tools" -> R.drawable.category_tools
    "furniture" -> R.drawable.category_furniture
    "garden" -> R.drawable.category_garden
    "laundry" -> R.drawable.category_laundry
    "computer" -> R.drawable.category_computer
    "other" -> R.drawable.category_other
    "unassigned" -> R.drawable.category_unassigned
    else -> R.drawable.category_default
}
