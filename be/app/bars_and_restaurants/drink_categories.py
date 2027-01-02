DRINK_CATEGORIES = [
    {"category": "drinks_trending", "label": "🔥 Em Alta", "description": "Moscow Mule, Aperol Spritz, Espresso Martini"},
    {"category": "cachaça_cocktails", "label": "🇧🇷 Drinks Brasileiros", "description": "Caipirinha, Rabo de Galo, Batidas"},
    {"category": "drinks_classicos", "label": "🍸 Clássicos", "description": "Mojito, Margarita, Piña Colada"},
    {"category": "batidas", "label": "🥤 Batidas", "description": "Coco, Maracujá, Amendoim"},
    {"category": "cervejas", "label": "🍺 Cervejas", "description": "Chopp, Long Necks, Artesanais"},
    {"category": "destilados", "label": "🥃 Destilados", "description": "Shots, Cachaça, Rum, Tequila"},
]
HIGHLIGHT_CATEGORIES = [c["category"] for c in DRINK_CATEGORIES if c["category"] != "drinks_trending"]
