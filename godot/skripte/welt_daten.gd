class_name WeltDaten
extends RefCounted
## Fixed game data from welt.js (hulls, calibres, research, sea areas, nations, names).

const HULLS := {
	"dd": {"name": "Zerstörer", "min_t": 600, "max_t": 2800, "length": 118, "lb": 10.5, "struct": 0.32, "speed": [26, 40], "max_cal": 152, "min_cal": 76,
		"turrets": [1, 5], "barrels": [1, 2], "sec": [0, 0], "sec_cal": 0, "torps": [0, 16], "belt_max": 25, "deck_max": 20},
	"cl": {"name": "Leichter Kreuzer", "min_t": 2500, "max_t": 11000, "length": 190, "lb": 9.8, "struct": 0.38, "speed": [24, 37], "max_cal": 152, "min_cal": 102,
		"turrets": [2, 5], "barrels": [1, 3], "sec": [0, 8], "sec_cal": 127, "torps": [0, 12], "belt_max": 120, "deck_max": 60},
	"ca": {"name": "Schwerer Kreuzer", "min_t": 7000, "max_t": 20000, "length": 210, "lb": 9.3, "struct": 0.37, "speed": [24, 35], "max_cal": 254, "min_cal": 152,
		"turrets": [2, 5], "barrels": [1, 3], "sec": [0, 12], "sec_cal": 127, "torps": [0, 12], "belt_max": 200, "deck_max": 100},
	"bc": {"name": "Schlachtkreuzer", "min_t": 16000, "max_t": 50000, "length": 265, "lb": 8.4, "struct": 0.34, "speed": [25, 34], "max_cal": 406, "min_cal": 254,
		"turrets": [2, 5], "barrels": [1, 4], "sec": [0, 20], "sec_cal": 152, "torps": [0, 8], "belt_max": 350, "deck_max": 150},
	"bb": {"name": "Schlachtschiff", "min_t": 16000, "max_t": 75000, "length": 270, "lb": 7.0, "struct": 0.36, "speed": [18, 32], "max_cal": 460, "min_cal": 254,
		"turrets": [2, 5], "barrels": [1, 4], "sec": [0, 24], "sec_cal": 152, "torps": [0, 4], "belt_max": 500, "deck_max": 250},
}
const HULL_ORDER := ["dd", "cl", "ca", "bc", "bb"]
const CALIBERS := [76, 102, 120, 127, 152, 203, 254, 283, 305, 343, 356, 381, 406, 460]

const TURRET_LAYOUTS := {
	1: [[0.22, "fore", false]],
	2: [[0.22, "fore", false], [0.80, "aft", false]],
	3: [[0.20, "fore", false], [0.30, "fore", true], [0.80, "aft", false]],
	4: [[0.20, "fore", false], [0.30, "fore", true], [0.70, "aft", true], [0.80, "aft", false]],
	5: [[0.17, "fore", false], [0.27, "fore", true], [0.52, "mid", false], [0.72, "aft", true], [0.83, "aft", false]],
}

const SHIPYARD_MAX_T := [0, 12000, 25000, 40000, 55000, 80000]

const HULL_UNLOCKS := [
	{"label": "Schwerer Kreuzer", "hull": "ca", "money": 60000, "minutes": 12 * 60, "prestige": 30, "year": 1900},
	{"label": "Schlachtkreuzer", "hull": "bc", "money": 250000, "minutes": 3 * 1440, "prestige": 150, "year": 1908},
	{"label": "Schlachtschiff", "hull": "bb", "money": 500000, "minutes": 6 * 1440, "prestige": 400, "year": 1906},
]
const BASE_HULLS := ["dd", "cl"]
const BASE_MAX_CAL := 152
const CALIBER_UNLOCKS := [
	{"label": "20,3 cm", "cal": 203, "money": 40000, "minutes": 8 * 60, "prestige": 10, "year": 1900},
	{"label": "25,4 cm", "cal": 254, "money": 90000, "minutes": 18 * 60, "prestige": 40, "year": 1900},
	{"label": "28,3 und 30,5 cm", "cal": 305, "money": 160000, "minutes": 36 * 60, "prestige": 100, "year": 1904},
	{"label": "34,3 und 35,6 cm", "cal": 356, "money": 260000, "minutes": 60 * 60, "prestige": 220, "year": 1910},
	{"label": "38,1 cm", "cal": 381, "money": 380000, "minutes": 84 * 60, "prestige": 350, "year": 1913},
	{"label": "40,6 cm", "cal": 406, "money": 520000, "minutes": 6 * 1440, "prestige": 500, "year": 1920},
	{"label": "46 cm", "cal": 460, "money": 700000, "minutes": 8 * 1440, "prestige": 700, "year": 1937},
]

const TECH_MAX := 5
# Order as in welt.js (decides getTech, enemy research …)
static var TECHS := {
	"schiffstypen": {"name": "Schiffstypen", "desc": "Schaltet größere Schiffstypen frei", "kind": "Freischaltung", "levels": HULL_UNLOCKS, "max": HULL_UNLOCKS.size()},
	"kaliber": {"name": "Geschützkaliber", "desc": "Schaltet größere Kaliber für die Hauptartillerie frei", "kind": "Freischaltung", "levels": CALIBER_UNLOCKS, "max": CALIBER_UNLOCKS.size()},
	"feuerleitung": {"name": "Feuerleitung", "desc": "+8 % Treffgenauigkeit je Stufe", "kind": "Gefecht", "max": TECH_MAX},
	"geschuetze": {"name": "Geschütztechnik", "desc": "+5 % Durchschlag und −4 % Nachladezeit je Stufe", "kind": "Gefecht", "max": TECH_MAX},
	"panzerstahl": {"name": "Panzerstahl", "desc": "+6 % Schutzwirkung der Panzerung je Stufe", "kind": "Gefecht", "max": TECH_MAX},
	"torpedos": {"name": "Torpedotechnik", "desc": "+12 % Torpedoreichweite und -wirkung je Stufe", "kind": "Gefecht", "max": TECH_MAX},
	"optik": {"name": "Optik & Entfernungsmesser", "desc": "+8 % Sichtweite je Stufe", "kind": "Gefecht", "max": TECH_MAX},
	"maschinenbau": {"name": "Maschinenbau", "desc": "−6 % Maschinengewicht je Stufe", "kind": "Konstruktion", "max": TECH_MAX},
	"rumpfbau": {"name": "Rumpfbau", "desc": "−3 % Rumpfgewicht je Stufe", "kind": "Konstruktion", "max": TECH_MAX},
}
const BATTLE_TECHS := ["feuerleitung", "geschuetze", "panzerstahl", "torpedos", "optik"]

const RANKS := [[0, "Grün"], [100, "Geübt"], [250, "Erfahren"], [500, "Veteran"], [900, "Elite"]]
const WEATHER := [["Klar", 1.0, 4], ["Leichter Dunst", 0.82, 3], ["Diesig", 0.65, 2], ["Nebel", 0.45, 1]]

const REGIONS := {
	"heimat": {"name": "Heimatgewässer", "x": 800, "y": 470, "income": 0, "home": "player", "start": 100, "nb": ["kueste", "ostsee", "skagerrak"]},
	"ostsee": {"name": "Westliche Ostsee", "x": 930, "y": 360, "income": 25, "start": 70, "nb": ["heimat", "skagerrak"]},
	"kueste": {"name": "Helgoländer Bucht", "x": 650, "y": 480, "income": 30, "start": 65, "nb": ["heimat", "dogger", "skagerrak"]},
	"skagerrak": {"name": "Skagerrak", "x": 770, "y": 280, "income": 35, "start": 45, "nb": ["heimat", "ostsee", "kueste", "nordsee"]},
	"dogger": {"name": "Doggerbank", "x": 500, "y": 410, "income": 40, "start": 35, "nb": ["kueste", "nordsee", "kanal"]},
	"nordsee": {"name": "Nördliche Nordsee", "x": 580, "y": 240, "income": 45, "start": 25, "nb": ["skagerrak", "dogger", "shetland", "nordmeer"]},
	"kanal": {"name": "Ärmelkanal", "x": 370, "y": 530, "income": 50, "start": 15, "nb": ["dogger", "atlantik"]},
	"shetland": {"name": "Shetland-Passage", "x": 400, "y": 130, "income": 45, "start": 15, "nb": ["nordsee", "nordmeer", "atlantik"]},
	"nordmeer": {"name": "Nordmeer", "x": 700, "y": 80, "income": 35, "start": 25, "nb": ["nordsee", "shetland"]},
	"atlantik": {"name": "Feindliche Heimatgewässer", "x": 170, "y": 330, "income": 100, "home": "enemy", "start": 0, "nb": ["kanal", "shetland"]},
}

const TERRAIN := {
	"ostsee": {"coast": "south", "mines": 2},
	"kueste": {"coast": "south", "mines": 3},
	"skagerrak": {"coast": "north", "mines": 2},
	"dogger": {"coast": null, "mines": 1},
	"nordsee": {"coast": null, "mines": 0},
	"kanal": {"coast": "north", "mines": 3},
	"shetland": {"coast": "north", "mines": 1},
	"nordmeer": {"coast": "south", "mines": 0},
	"atlantik": {"coast": "north", "mines": 3},
}
const BATTERY_NAMES := ["Fort Duncan", "Fort Albert", "Battery Grange", "Fort Rowner", "Battery Langdon", "Fort Victoria"]

const ADMIRAL_RANKS := [[0, "Kommodore", "Kom."], [150, "Konteradmiral", "KAdm."], [400, "Vizeadmiral", "VAdm."],
	[800, "Admiral", "Adm."], [1500, "Großadmiral", "GAdm."]]
const ADMIRAL_NAMES := ["Albrecht Brandt", "Friedrich Kessler", "Otto Landmann", "Karl Wendhausen", "Wilhelm Sternberg",
	"Heinrich Vollmer", "Ernst Rahden", "Paul Treskow"]
const ADMIRAL_AT_PRESTIGE := [0, 60, 200]

const ORDEN := [[100000, "Bronzener Anker", 5], [250000, "Silberner Anker", 10], [500000, "Goldener Anker", 15],
	[1000000, "Goldener Anker mit Eichenlaub", 20], [2000000, "Großkreuz der Admiralität", 30]]
const STUFEN := [null, {"feind": 1, "lohn": 1}, {"feind": 1.25, "lohn": 1.4}, {"feind": 1.5, "lohn": 1.9}, {"feind": 1.8, "lohn": 2.6}, {"feind": 2.2, "lohn": 3.5}]

const MERCHANT_NAMES := ["Hansa-Stern", "Elise Woermann", "Kap Arkona", "Nordland", "Marie Rickmers", "Bremerhaven",
	"Emden", "Lübeck", "Ostfriesland", "Seestern", "Glückauf", "Hamburg", "Westerland", "Rostock"]
const ENEMY_MERCHANT_NAMES := ["City of Leeds", "Clan Macleod", "Port Elliot", "Sutherland", "Baron Ardrossan",
	"Ocean Pride", "Cardiff Trader", "King Malcolm", "Silverbelle", "Dunvegan Castle"]

const THEATRES := {
	"nordsee": {"id": "nordsee", "name": "Nordsee", "desc": "Raue See, oft Dunst und Nebel", "weather": [4, 3, 2, 1], "sea": ["17476b", "0b2236"]},
	"pazifik": {"id": "pazifik", "name": "Pazifik", "desc": "Weite Wasser, meist klare Sicht", "weather": [7, 3, 1, 0.4], "sea": ["145a85", "08243f"]},
	"mittelmeer": {"id": "mittelmeer", "name": "Mittelmeer", "desc": "Ruhige See, fast immer klar", "weather": [8, 3, 0.8, 0.2], "sea": ["1a6a8f", "0a2a45"]},
}

static var NATIONS := _nationen()


static func _nationen() -> Dictionary:
	var n := {
		"de": {
			"id": "de", "name": "Deutsches Kaiserreich", "short": "Deutschland", "navy": "Kaiserliche Marine", "flag": "🇩🇪",
			"currency": "ℳ", "currencyName": "Mark", "theatre": "nordsee", "rival": "gb",
			"ownMerchants": MERCHANT_NAMES, "admirals": ADMIRAL_NAMES,
			"forts": ["Batterie Hornum", "Fort Kugelbake", "Batterie Wangerooge", "Fort Grimmershörn", "Batterie Langlütjen", "Fort Brinkamahof"],
			"armor": 1.08, "build": 1.10, "magazine": 1,
			"bonus": "Krupp-Panzerstahl: +8 % Schutzwirkung der Panzerung",
			"weakness": "Kleinere Werftindustrie: Schiffbau dauert 10 % länger",
			"regionNames": {}, "mirror": false,
			"starters": ["Z-Klasse 1", "Kreuzer-Klasse A"],
			"landing": "Unternehmen Albion (1917)",
		},
		"gb": {
			"id": "gb", "name": "Vereinigtes Königreich", "short": "Großbritannien", "navy": "Royal Navy", "flag": "🇬🇧",
			"currency": "£", "currencyName": "Pfund", "theatre": "nordsee", "rival": "de",
			"ownMerchants": ENEMY_MERCHANT_NAMES,
			"admirals": ["Edward Hastings", "Arthur Pemberton", "George Whitcombe", "Henry Ashford", "Charles Wainwright",
				"Frederick Mallory", "Richard Thornbury", "William Carrick"],
			"forts": BATTERY_NAMES,
			"armor": 1, "build": 0.85, "magazine": 5,
			"bonus": "Größte Werftindustrie der Welt: Schiffbau 15 % schneller",
			"weakness": "Unsichere Munitionskammern: Kammerexplosionen fünfmal so wahrscheinlich, schon ab 20,3 cm",
			"regionNames": {
				"heimat": "Heimatgewässer", "ostsee": "Irische See", "kueste": "Themsemündung", "skagerrak": "Firth of Forth",
				"dogger": "Doggerbank", "nordsee": "Nördliche Nordsee", "kanal": "Helgoländer Bucht", "shetland": "Skagerrak",
				"nordmeer": "Norwegische See", "atlantik": "Feindliche Heimatgewässer",
			},
			"mirror": true,
			"starters": ["A-Klasse", "Town-Klasse"],
			"landing": "Gallipoli (1915)",
		},
		"us": {
			"id": "us", "name": "Vereinigte Staaten", "short": "USA", "navy": "United States Navy", "flag": "🇺🇸",
			"currency": "$", "currencyName": "Dollar", "theatre": "pazifik", "rival": "jp",
			"ownMerchants": ["Liberty Bell", "Golden Gate", "Oregon Trader", "Pacific Star", "Lone Star", "Columbia",
				"Seattle Spirit", "President Taft", "Matsonia", "Manoa", "Hawaiian", "City of Honolulu"],
			"admirals": ["Henry Caldwell", "Thomas Whitfield", "James Harlan", "Robert Ashby", "William Prescott",
				"Charles Benning", "George Halloway", "Frank Morrow"],
			"forts": ["Fort Kamehameha", "Battery Harlow", "Fort Mills", "Battery Hearn", "Fort Hughes", "Battery Way"],
			"armor": 1, "build": 1, "magazine": 1, "income": 1.15, "optics": 0.9,
			"bonus": "Größte Volkswirtschaft: Staatshaushalt +15 %",
			"weakness": "Wenig Übung in schlechter Sicht: −10 % Sichtweite",
			"regionNames": {
				"heimat": "Heimatgewässer", "ostsee": "Westküste", "kueste": "Hawaii", "skagerrak": "Golf von Alaska",
				"dogger": "Marshallinseln", "nordsee": "Midway", "kanal": "Marianen", "shetland": "Bonininseln",
				"nordmeer": "Alëuten", "atlantik": "Feindliche Heimatgewässer",
			},
			"mirror": false,
			"starters": ["Bainbridge-Klasse", "Chester-Klasse"],
			"landing": "Veracruz (1914)",
		},
		"jp": {
			"id": "jp", "name": "Kaiserreich Japan", "short": "Japan", "navy": "Kaiserlich Japanische Marine", "flag": "🇯🇵",
			"currency": "¥", "currencyName": "Yen", "theatre": "pazifik", "rival": "us",
			"ownMerchants": ["Hikawa Maru", "Asama Maru", "Tatsuta Maru", "Kamakura Maru", "Heian Maru", "Hie Maru",
				"Nitta Maru", "Yawata Maru", "Terukuni Maru", "Yasukuni Maru", "Taiyo Maru", "Shinyo Maru"],
			"admirals": ["Takeo Yamashiro", "Kenji Ozawa", "Hiroshi Kurita", "Saburo Nishimura", "Ichiro Takagi",
				"Shiro Kondo", "Masao Abe", "Goro Hara"],
			"forts": ["Festung Tateyama", "Batterie Kannonzaki", "Festung Futtsu", "Batterie Jogashima", "Festung Yura", "Batterie Shimonoseki"],
			"armor": 1, "build": 1, "magazine": 1, "torp": 1.2, "income": 0.95,
			"bonus": "Langlanze-Torpedos: +20 % Torpedoreichweite und -wirkung",
			"weakness": "Kleine Volkswirtschaft: Staatshaushalt −5 %",
			"regionNames": {
				"heimat": "Heimatgewässer", "ostsee": "Japanisches Meer", "kueste": "Bonininseln", "skagerrak": "Kurilen",
				"dogger": "Marianen", "nordsee": "Wake", "kanal": "Hawaii", "shetland": "Midway",
				"nordmeer": "Alëuten", "atlantik": "Feindliche Heimatgewässer",
			},
			"mirror": true,
			"starters": ["Kamikaze-Klasse", "Tone-Klasse"],
			"landing": "Tsingtau (1914)",
		},
		"fr": {
			"id": "fr", "name": "Französische Republik", "short": "Frankreich", "navy": "Marine nationale", "flag": "🇫🇷",
			"currency": "₣", "currencyName": "Franc", "theatre": "mittelmeer", "rival": "it",
			"ownMerchants": ["Ville d’Alger", "Gouverneur Général", "Lamoricière", "Djenné", "Président Dal Piaz", "El Mansour",
				"Ville d’Oran", "Sidi Brahim", "Chanzy", "Timgad", "Mustapha", "Marsa"],
			"admirals": ["Louis Darnand", "Henri Castex", "Pierre Lacaze", "Jean Moreau", "Émile Guépratte",
				"Charles Ravel", "Georges Fournier", "Paul Ronarc’h"],
			"forts": ["Fort Lamalgue", "Batterie du Cap Brun", "Fort Saint-Louis", "Batterie de Cépet", "Fort Balaguier", "Batterie du Mourillon"],
			"armor": 1, "build": 1, "magazine": 1, "reload": 0.92, "acc": 0.95,
			"bonus": "Schnellfeuernde Geschütze: Nachladezeit −8 %",
			"weakness": "Veraltete Feuerleitung: −5 % Treffgenauigkeit",
			"regionNames": {
				"heimat": "Heimatgewässer", "ostsee": "Golf du Lion", "kueste": "Balearen", "skagerrak": "Korsika",
				"dogger": "Algerische Küste", "nordsee": "Ligurisches Meer", "kanal": "Straße von Sizilien", "shetland": "Tyrrhenisches Meer",
				"nordmeer": "Straße von Bonifacio", "atlantik": "Feindliche Heimatgewässer",
			},
			"mirror": true,
			"starters": ["Bouclier-Klasse", "Gloire-Klasse"],
			"landing": "Alhucemas (1925)",
		},
		"it": {
			"id": "it", "name": "Königreich Italien", "short": "Italien", "navy": "Regia Marina", "flag": "🇮🇹",
			"currency": "₤", "currencyName": "Lira", "theatre": "mittelmeer", "rival": "fr",
			"ownMerchants": ["Città di Napoli", "Principessa Mafalda", "Duca degli Abruzzi", "Città di Genova", "Lombardia",
				"Calabria", "Sicilia", "Venezia", "Palermo", "Città di Tripoli", "Giulio Cesare", "Ausonia"],
			"admirals": ["Alberto Ferraris", "Carlo Bergamini", "Luigi Rizzo", "Paolo Thaon", "Umberto Cagni",
				"Enrico Millo", "Giovanni Sechi", "Ernesto Burzagli"],
			"forts": ["Forte Santa Teresa", "Batteria Castellana", "Forte Pozzuoli", "Batteria Vittoria", "Forte Maddalena", "Batteria Mameli"],
			"armor": 0.95, "build": 1, "magazine": 1, "acc": 1.08,
			"bonus": "Präzise Ansaldo-Geschütze: +8 % Treffgenauigkeit",
			"weakness": "Leichte Panzerung zugunsten der Fahrt: −5 % Schutzwirkung",
			"regionNames": {
				"heimat": "Heimatgewässer", "ostsee": "Adria", "kueste": "Golf von Neapel", "skagerrak": "Golf von Tarent",
				"dogger": "Straße von Sizilien", "nordsee": "Tyrrhenisches Meer", "kanal": "Balearen", "shetland": "Ligurisches Meer",
				"nordmeer": "Straße von Bonifacio", "atlantik": "Feindliche Heimatgewässer",
			},
			"mirror": false,
			"starters": ["Soldato-Klasse", "Quarto-Klasse"],
			"landing": "Tripolis (1911)",
		},
	}
	n.de.names = {
		"capital": ["Brandenburg", "Thüringen", "Sachsen", "Westfalen", "Pommern", "Hessen", "Rheinland", "Nordmark",
			"Ostfriesland", "Oldenburg", "Posen", "Helgoland", "Kaiser", "König", "Markgraf", "Derfflinger", "Seydlitz", "Moltke"],
		"cruiser": ["Hansa", "Victoria", "Hagen", "Elbe", "Weser", "Donau", "Mosel", "Ems", "Oder", "Saar", "Lahn", "Ruhr",
			"Brummer", "Emden", "Dresden", "Karlsruhe", "Königsberg", "Nürnberg", "Stralsund", "Kolberg"],
		"light": ["Adler", "Falke", "Greif", "Sturm", "Blitz", "Orkan", "Kormoran", "Seeadler", "Wolf", "Iltis", "Möwe",
			"Condor", "Albatros", "Wiking", "Triton", "Poseidon", "Luchs", "Jaguar", "Tiger", "Panther", "Leopard", "Habicht"],
	}
	n.gb.names = {
		"capital": ["Dreadnought", "Bellerophon", "Temeraire", "St Vincent", "Collingwood", "Neptune", "Colossus", "Hercules",
			"Orion", "Monarch", "Conqueror", "Thunderer", "Lion", "Princess Royal", "Queen Mary", "Tiger", "Iron Duke",
			"Marlborough", "Benbow", "Emperor of India", "Warspite", "Valiant", "Barham", "Malaya", "Revenge", "Royal Oak",
			"Ramillies", "Resolution", "Agincourt", "Indomitable", "Inflexible", "Sovereign"],
		"cruiser": ["Arethusa", "Galatea", "Inconstant", "Phaeton", "Caroline", "Comus", "Dauntless", "Intrepid", "Mercury",
			"Avenger", "Defiance", "Vigilant", "Gallant", "Resolute", "Centurion", "Implacable", "Formidable", "Courageous"],
		"light": ["Acheron", "Ariel", "Laforey", "Lance", "Legion", "Swordfish", "Kestrel", "Harrier", "Corsair", "Hotspur",
			"Tempest", "Lookout", "Lydiard", "Musketeer", "Hardy", "Garland", "Shark", "Sparrowhawk", "Ardent", "Fortune"],
	}
	n.us.names = {
		"capital": ["South Carolina", "Michigan", "Delaware", "North Dakota", "Florida", "Utah", "Wyoming", "Arkansas", "New York",
			"Texas", "Nevada", "Oklahoma", "Pennsylvania", "Arizona", "New Mexico", "Mississippi", "Idaho", "Tennessee",
			"California", "Colorado", "Maryland", "West Virginia", "Washington", "Lexington"],
		"cruiser": ["Chester", "Birmingham", "Salem", "Omaha", "Milwaukee", "Cincinnati", "Raleigh", "Detroit", "Richmond",
			"Concord", "Trenton", "Marblehead", "Memphis", "Pensacola", "Salt Lake City", "Northampton", "Chicago", "Houston",
			"Augusta", "Portland", "Indianapolis"],
		"light": ["Bainbridge", "Hopkins", "Lawrence", "Truxtun", "Whipple", "Worden", "Perkins", "Sterett", "McCall",
			"Burrows", "Warrington", "Mayrant", "Monaghan", "Trippe", "Walke", "Ammen", "Patterson", "Fanning", "Jarvis",
			"Henley", "Paulding", "Drayton"],
	}
	n.jp.names = {
		"capital": ["Satsuma", "Aki", "Kawachi", "Settsu", "Fusō", "Yamashiro", "Ise", "Hyūga", "Nagato", "Mutsu", "Kaga",
			"Tosa", "Amagi", "Akagi", "Kongō", "Hiei", "Haruna", "Kirishima", "Ibuki", "Kurama", "Ikoma", "Tsukuba"],
		"cruiser": ["Tone", "Chikuma", "Yahagi", "Hirado", "Tenryū", "Tatsuta", "Kuma", "Tama", "Kitakami", "Ōi", "Kiso",
			"Nagara", "Isuzu", "Natori", "Yura", "Kinu", "Abukuma", "Sendai", "Jintsū", "Naka", "Furutaka", "Kako", "Aoba"],
		"light": ["Kamikaze", "Asakaze", "Harukaze", "Shirakumo", "Asashio", "Umikaze", "Yamakaze", "Sakura", "Tachibana",
			"Kaba", "Kiri", "Sugi", "Kashiwa", "Matsu", "Momo", "Hinoki", "Kaede", "Isokaze", "Hamakaze", "Tanikaze",
			"Minekaze", "Fubuki"],
	}
	n.fr.names = {
		"capital": ["Danton", "Voltaire", "Mirabeau", "Diderot", "Condorcet", "Vergniaud", "Courbet", "Jean Bart", "France",
			"Paris", "Bretagne", "Provence", "Lorraine", "Normandie", "Languedoc", "Flandre", "Gascogne", "Béarn",
			"Dunkerque", "Strasbourg", "Richelieu", "Clemenceau"],
		"cruiser": ["Gloire", "Gueydon", "Montcalm", "Dupleix", "Desaix", "Kléber", "Léon Gambetta", "Jules Ferry", "Victor Hugo",
			"Jules Michelet", "Ernest Renan", "Edgar Quinet", "Waldeck-Rousseau", "Duguay-Trouin", "Lamotte-Picquet",
			"Primauguet", "Suffren", "Colbert", "Foch", "Dupleix II"],
		"light": ["Bouclier", "Casque", "Dague", "Boutefeu", "Fourche", "Cimeterre", "Commandant Rivière", "Bisson", "Renaudin",
			"Mangini", "Magon", "Protet", "Enseigne Roux", "Arquebuse", "Bourrasque", "Orage", "Ouragan",
			"Tempête", "Simoun", "Mistral", "Tramontane", "Typhon"],
	}
	n.it.names = {
		"capital": ["Dante Alighieri", "Giulio Cesare", "Conte di Cavour", "Leonardo da Vinci", "Andrea Doria", "Caio Duilio",
			"Francesco Caracciolo", "Cristoforo Colombo", "Marcantonio Colonna", "Francesco Morosini", "Littorio",
			"Vittorio Veneto", "Roma", "Impero", "Regina Elena", "Napoli"],
		"cruiser": ["Quarto", "Nino Bixio", "Marsala", "Taranto", "Bari", "Brindisi", "Trento", "Trieste", "Bolzano", "Zara",
			"Fiume", "Gorizia", "Pola", "Alberico da Barbiano", "Bartolomeo Colleoni", "Giovanni delle Bande Nere",
			"Luigi Cadorna", "Armando Diaz", "Raimondo Montecuccoli", "Eugenio di Savoia"],
		"light": ["Soldato", "Bersagliere", "Corazziere", "Granatiere", "Alpino", "Fuciliere", "Artigliere", "Lanciere",
			"Ascaro", "Carabiniere", "Garibaldino", "Pontiere", "Folgore", "Baleno", "Lampo", "Fulmine", "Freccia", "Dardo",
			"Saetta", "Strale", "Turbine", "Aquilone"],
	}
	# derived: enemy name, merchant ships of both sides, coastal batteries = the enemy's fortresses
	for k in n:
		var x: Dictionary = n[k]
		var r: Dictionary = n[x.rival]
		x.enemyName = r.short
		x.merchants = x.ownMerchants
		x.enemyMerchants = r.ownMerchants
		x.batteries = r.forts
	return n


const YEAR_START := 1900
const DAYS_PER_YEAR := 2
const ERA_EVENTS := [
	{"year": 1904, "text": "Russisch-Japanischer Krieg: Die Seeschlachten im Fernen Osten zeigen den Wert schwerer Geschütze auf große Entfernung."},
	{"year": 1906, "text": "HMS Dreadnought läuft vom Stapel – das erste „All-Big-Gun“-Schlachtschiff. Ab jetzt können Schlachtschiffe erforscht werden."},
	{"year": 1908, "text": "Mit HMS Invincible entsteht ein neuer Typ: der Schlachtkreuzer. Er kann jetzt erforscht werden."},
	{"year": 1910, "text": "Das Wettrüsten zur See beschleunigt sich: Kaliber von 34,3 und 35,6 cm werden möglich."},
	{"year": 1913, "text": "Ölfeuerung und 38,1-cm-Geschütze: Die schnellen Schlachtschiffe der Queen-Elizabeth-Klasse setzen neue Maßstäbe."},
	{"year": 1914, "text": "⚔ Der Große Krieg beginnt. Kriegswirtschaft: Der Staatshaushalt steigt um 20 % (bis 1918)."},
	{"year": 1916, "text": "Skagerrakschlacht: die größte Seeschlacht des Krieges. Die Admiralitäten ziehen ihre Lehren."},
	{"year": 1918, "text": "Waffenstillstand. Die Kriegswirtschaft endet, der Staatshaushalt sinkt wieder."},
	{"year": 1920, "text": "Nach dem Krieg: 40,6-cm-Geschütze werden möglich (Colorado- und Nagato-Klasse)."},
	{"year": 1922, "text": "Washingtoner Flottenvertrag: Schiffe über 35 000 t kosten 25 % mehr (bis 1936)."},
	{"year": 1930, "text": "Londoner Flottenkonferenz: Die Vertragsgrenzen bleiben bestehen."},
	{"year": 1936, "text": "Die Flottenverträge laufen aus – große Schlachtschiffe kosten wieder den normalen Preis."},
	{"year": 1937, "text": "Wettrüsten der Superschlachtschiffe: 46-cm-Geschütze werden möglich (Yamato-Klasse)."},
]

const MISSION_TYPES := {
	"easy": {"pool": ["dd", "cl"], "titles": ["Zerstörervorstoß abwehren", "Leichte Kräfte stellen", "Vorpostenlinie sichern"]},
	"medium": {"pool": ["cl", "ca", "dd"], "titles": ["Kreuzergefecht", "Aufklärungsverband angreifen", "Geleitzug abfangen"]},
	"hard": {"pool": ["bb", "bc", "ca", "dd"], "titles": ["Entscheidungsschlacht", "Schlachtflotte stellen", "Feindliches Geschwader vernichten"]},
}

const TEST_FLEET := [
	["bb", 45000, "Testklasse Schlachtschiff", 2],
	["bc", 32000, "Testklasse Schlachtkreuzer", 1],
	["ca", 13000, "Testklasse Schwerer Kreuzer", 2],
	["cl", 7000, "Testklasse Leichter Kreuzer", 2],
	["dd", 1800, "Testklasse Zerstörer", 4],
]

const BIRTHPLACES := {
	"de": ["Kiel", "Wilhelmshaven", "Danzig", "Hamburg", "Bremen", "Stettin", "Lübeck", "Rostock", "Königsberg", "Flensburg"],
	"gb": ["Portsmouth", "Plymouth", "Edinburgh", "Chatham", "Bristol", "Liverpool", "Glasgow", "Dover", "Southampton", "Belfast"],
	"us": ["Boston", "Norfolk", "Baltimore", "Philadelphia", "San Francisco", "San Diego", "Charleston", "Annapolis", "Seattle", "New Orleans"],
	"jp": ["Kure", "Sasebo", "Yokosuka", "Maizuru", "Kagoshima", "Nagasaki", "Hiroshima", "Tokio", "Sendai", "Kanazawa"],
	"fr": ["Brest", "Toulon", "Lorient", "Cherbourg", "Rochefort", "Marseille", "Bordeaux", "Saint-Malo", "Nantes", "Le Havre"],
	"it": ["La Spezia", "Tarent", "Neapel", "Venedig", "Genua", "Livorno", "Palermo", "Ancona", "Brindisi", "Messina"],
}
const NAVAL_SCHOOL := {"de": "Marineakademie Kiel", "gb": "Royal Naval College, Dartmouth", "us": "Naval Academy, Annapolis",
	"jp": "Marineakademie Etajima", "fr": "École navale, Brest", "it": "Accademia Navale, Livorno"}
const TRAITS := ["gilt als besonnener Taktiker", "gilt als Draufgänger", "ist ein Meister der Artillerie",
	"ist bei den Mannschaften beliebt", "gilt als strenger Ausbilder", "ist für seine Nachtgefechtsübungen bekannt"]
