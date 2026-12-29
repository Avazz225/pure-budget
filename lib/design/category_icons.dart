import 'package:flutter/material.dart';

/// Icons a category can have. The keys are stored and synced: never rename or
/// remove one, only add.
const Map<String, IconData> categoryIcons = {
  "basket": Icons.shopping_basket_rounded,
  "cart": Icons.shopping_cart_rounded,
  "bag": Icons.shopping_bag_rounded,
  "restaurant": Icons.restaurant_rounded,
  "cafe": Icons.local_cafe_rounded,
  "bakery": Icons.bakery_dining_rounded,
  "home": Icons.home_rounded,
  "bolt": Icons.bolt_rounded,
  "water": Icons.water_drop_rounded,
  "heating": Icons.local_fire_department_rounded,
  "wifi": Icons.wifi_rounded,
  "phone": Icons.smartphone_rounded,
  "subscriptions": Icons.subscriptions_rounded,
  "tv": Icons.tv_rounded,
  "insurance": Icons.verified_user_rounded,
  "bank": Icons.account_balance_rounded,
  "savings": Icons.savings_rounded,
  "payments": Icons.payments_rounded,
  "receipt": Icons.receipt_long_rounded,
  "car": Icons.directions_car_rounded,
  "fuel": Icons.local_gas_station_rounded,
  "bus": Icons.directions_bus_rounded,
  "train": Icons.train_rounded,
  "bike": Icons.directions_bike_rounded,
  "flight": Icons.flight_rounded,
  "hotel": Icons.hotel_rounded,
  "ticket": Icons.confirmation_number_rounded,
  "games": Icons.sports_esports_rounded,
  "music": Icons.music_note_rounded,
  "movie": Icons.movie_rounded,
  "sport": Icons.fitness_center_rounded,
  "outdoor": Icons.park_rounded,
  "book": Icons.menu_book_rounded,
  "school": Icons.school_rounded,
  "work": Icons.work_rounded,
  "health": Icons.medical_services_rounded,
  "pharmacy": Icons.medication_rounded,
  "care": Icons.spa_rounded,
  "hair": Icons.content_cut_rounded,
  "clothes": Icons.checkroom_rounded,
  "child": Icons.child_care_rounded,
  "family": Icons.family_restroom_rounded,
  "pets": Icons.pets_rounded,
  "gift": Icons.redeem_rounded,
  "party": Icons.celebration_rounded,
  "charity": Icons.volunteer_activism_rounded,
  "tools": Icons.handyman_rounded,
  "furniture": Icons.chair_rounded,
  "garden": Icons.local_florist_rounded,
  "laundry": Icons.local_laundry_service_rounded,
  "computer": Icons.computer_rounded,
  "other": Icons.category_rounded,
};

const IconData unassignedIcon = Icons.help_outline_rounded;

/// The first match counts, so what is more specific comes first.
final List<(RegExp, String)> _iconWords = [
  for (final (words, icon) in const [
    ("versicher|insur|seguro|assur|assic|ubezp|sigorta|страх|保険|보험|保险", "insurance"),
    ("tank|fuel|\\bgas\\b|benzin|gasolin|carbur|paliw|бензин|ガソリン|주유|加油", "fuel"),
    ("apothek|pharma|farmac|medika|aptek|аптек|薬|약국|药", "pharmacy"),
    ("arzt|health|gesund|doctor|salud|sant[ée]|salute|zdrow|sağlık|здоров|医|의료|건강", "health"),
    ("lebensmittel|einkauf|supermarkt|grocer|\\bfood|super(mer|mar)|comida|aliment|courses|spesa|zakup|market|продукт|食費|食料|식비|食品|杂货", "basket"),
    ("restaurant|essen gehen|dining|ristor|restaur|рестор|外食|외식|餐", "restaurant"),
    ("kaffee|caf[eé]|coffee|кофе|カフェ|카페|咖啡", "cafe"),
    ("bäcker|baker|panader|boulang|panett|piekar", "bakery"),
    ("haustier|hund|katze|\\bpets?\\b|\\bdog|\\bcat\\b|mascot|animal|zwierz|питом|ペット|반려|宠物", "pets"),
    ("miete|wohn|\\brent|haus|house|\\bhome|alquiler|loyer|affitto|casa|czynsz|kira|аренд|жиль|家賃|住|월세|주거|房", "home"),
    ("strom|energie|electri|energy|électri|elettr|\\bluz\\b|prąd|elektrik|электр|電気|전기|电", "bolt"),
    ("wasser|\\bwater|\\bagua|\\beau\\b|acqua|\\bwoda|вода|水道|수도", "water"),
    ("heiz|heating|calef|chauff|riscald|ogrzew|отоплен|暖房|난방", "heating"),
    ("internet|wlan|wifi|dsl|интернет|ネット|인터넷|网络", "wifi"),
    ("handy|telefon|phone|mobilfunk|móvil|телефон|携帯|통신|手机", "phone"),
    ("abo\\b|abos\\b|abonn|subscri|suscrip|abbonam|subskry|abonelik|подписк|サブスク|구독|订阅|streaming", "subscriptions"),
    ("spar|rücklage|saving|ahorr|épargn|risparm|oszczęd|tasarruf|сбереж|貯金|저축|储蓄", "savings"),
    ("kredit|\\bbank|\\bloan|\\btax|steuer|банк|налог|税|은행|세금", "bank"),
    ("urlaub|reise|\\btravel|vacation|viaj|voyage|vacanz|viagg|podróż|wakacj|seyahat|tatil|путеш|отпуск|旅行|여행", "flight"),
    ("bahn|train|zug\\b|\\btren", "train"),
    ("\\bbus|öpnv|transit|transport|транспорт|交通|교통", "bus"),
    ("fahrrad|bike|bicy|\\bvélo|rower", "bike"),
    ("auto|\\bcar\\b|mobilit|kfz|coche|voiture|macchina|samoch|araba|машин|車|차량|汽车", "car"),
    ("sport|fitness|gym|спорт|スポーツ|운동|健身", "sport"),
    ("musik|music|música|musique|музык|音楽|음악|音乐", "music"),
    ("kino|movie|cinema|cine\\b|кино|映画|영화|电影", "movie"),
    ("spiel|gaming|\\bgames?\\b|игр|ゲーム|게임|游戏", "games"),
    ("freizeit|leisure|ocio|loisir|svago|tempo libero|rozryw|eğlence|развлеч|hobby|娯楽|여가|娱乐|fun\\b", "ticket"),
    ("kleid|cloth|ropa|vêtem|vestit|abbigl|ubran|giyim|одежд|服|의류|衣", "clothes"),
    ("friseur|\\bhair|peluq|coiff|parrucch|fryzj|美容院|미용", "hair"),
    ("drogerie|pflege|kosmet|beauty|cosmet|косметик|美容|화장", "care"),
    ("kind|\\bchild|\\bkids|niñ|enfant|bambin|dziec|çocuk|дет|子供|아이|孩子", "child"),
    ("famil|семь|家族|가족|家庭", "family"),
    ("geschenk|gift|regal|cadeau|prezent|hediye|подар|プレゼント|선물|礼物", "gift"),
    ("spende|charity|donat|donac|пожертв|寄付|기부|捐", "charity"),
    ("schule|bildung|studium|school|educat|escuela|école|scuola|szkoł|okul|образов|школ|教育|교육", "school"),
    ("buch|bücher|\\bbooks?\\b|libro|livre|książ|kitap|книг|本代|도서|书", "book"),
    ("möbel|furnit|mueble|meuble|mobili|mebl|mobilya|мебел|家具|가구", "furniture"),
    ("garten|garden|jardin|jardín|giardin|ogród|bahçe|сад|庭|정원", "garden"),
    ("handwerk|werkzeug|repar|\\btools?\\b|ремонт|修理|수리", "tools"),
    ("computer|technik|elektronik|software|\\btech|компьют|パソコン|컴퓨터|电脑", "computer"),
    ("arbeit|\\bwork|büro|office|работ|仕事|업무|工作", "work"),
    ("shopping|買い物|쇼핑|购物", "bag"),
    ("gebühr|rechnung|\\bbills?\\b|\\bfees?\\b|счет|счёт", "receipt"),
    ("sonstig|other|otros|autre|altro|\\binne|diğer|проч|другое|その他|기타|其他", "other"),
  ])
    (RegExp(words, caseSensitive: false), icon),
];

/// Suggests an icon for a category called [name], null if nothing fits.
String? guessCategoryIcon(String name) => _guesses[name] ??= _iconWords.where((entry) => entry.$1.hasMatch(name)).firstOrNull?.$2;

/// Lists ask for the same few names on every frame.
final Map<String, String?> _guesses = {};

/// The icon the user picked, otherwise one that fits [name].
IconData categoryIcon(String? key, {String? name, bool unassigned = false}) =>
  unassigned ? unassignedIcon : categoryIcons[key ?? (name == null ? null : guessCategoryIcon(name))] ?? Icons.label_rounded;
