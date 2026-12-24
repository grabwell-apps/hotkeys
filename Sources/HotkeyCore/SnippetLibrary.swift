import Foundation

/// Emoji shortcodes (H-A7.35): short names we chose from the emoji's Unicode names.
public enum EmojiShortcodes {
    public static let table: [String: String] = [
        "smile": "😄", "grin": "😁", "joy": "😂", "rofl": "🤣", "smiley": "😃", "laughing": "😆", "wink": "😉", "blush": "😊",
        "yum": "😋", "cool": "😎", "sunglasses": "😎", "heart_eyes": "😍", "kiss": "😘", "thinking": "🤔", "neutral": "😐",
        "expressionless": "😑", "unamused": "😒", "roll_eyes": "🙄", "smirk": "😏", "relieved": "😌", "pensive": "😔",
        "sleepy": "😪", "sleeping": "😴", "mask": "😷", "nerd": "🤓", "confused": "😕", "worried": "😟", "frown": "🙁",
        "open_mouth": "😮", "hushed": "😯", "astonished": "😲", "flushed": "😳", "pleading": "🥺", "cry": "😢", "sob": "😭",
        "scream": "😱", "angry": "😠", "rage": "😡", "skull": "💀", "poop": "💩", "clown": "🤡", "ghost": "👻", "alien": "👽",
        "robot": "🤖", "smiling_imp": "😈", "upside_down": "🙃", "money_mouth": "🤑", "hug": "🤗", "shush": "🤫", "zipper": "🤐",
        "party": "🥳", "starstruck": "🤩", "sweat_smile": "😅", "sweat": "😓", "innocent": "😇", "melting": "🫠", "salute": "🫡",
        "eyes": "👀", "wave": "👋", "ok_hand": "👌", "thumbsup": "👍", "+1": "👍", "thumbsdown": "👎", "-1": "👎", "clap": "👏",
        "pray": "🙏", "raised_hands": "🙌", "muscle": "💪", "point_up": "☝️", "point_right": "👉", "point_left": "👈",
        "point_down": "👇", "fist": "✊", "v": "✌️", "crossed_fingers": "🤞", "handshake": "🤝", "writing": "✍️", "shrug": "🤷",
        "facepalm": "🤦", "heart": "❤️", "orange_heart": "🧡", "yellow_heart": "💛", "green_heart": "💚", "blue_heart": "💙",
        "purple_heart": "💜", "black_heart": "🖤", "broken_heart": "💔", "sparkling_heart": "💖", "fire": "🔥", "sparkles": "✨",
        "star": "⭐", "100": "💯", "boom": "💥", "zap": "⚡", "rainbow": "🌈", "sun": "☀️", "cloud": "☁️", "snowflake": "❄️",
        "umbrella": "☔", "moon": "🌙", "earth": "🌍", "tada": "🎉", "confetti": "🎊", "balloon": "🎈", "gift": "🎁", "trophy": "🏆",
        "medal": "🏅", "rocket": "🚀", "car": "🚗", "airplane": "✈️", "bike": "🚲", "coffee": "☕", "tea": "🍵", "beer": "🍺",
        "wine": "🍷", "pizza": "🍕", "burger": "🍔", "cake": "🍰", "apple": "🍎", "banana": "🍌", "cookie": "🍪", "popcorn": "🍿",
        "dog": "🐶", "cat": "🐱", "mouse": "🐭", "bear": "🐻", "panda": "🐼", "fox": "🦊", "monkey": "🐒", "see_no_evil": "🙈",
        "unicorn": "🦄", "bee": "🐝", "bug": "🐛", "butterfly": "🦋", "turtle": "🐢", "snake": "🐍", "fish": "🐟", "whale": "🐳",
        "tree": "🌳", "flower": "🌸", "rose": "🌹", "sunflower": "🌻", "leaf": "🍃", "seedling": "🌱", "cactus": "🌵",
        "check": "✅", "white_check_mark": "✅", "x": "❌", "warning": "⚠️", "no_entry": "⛔", "question": "❓", "exclamation": "❗",
        "bulb": "💡", "memo": "📝", "pencil": "✏️", "book": "📖", "books": "📚", "paperclip": "📎", "pushpin": "📌", "link": "🔗",
        "lock": "🔒", "unlock": "🔓", "key": "🔑", "hammer": "🔨", "wrench": "🔧", "gear": "⚙️", "computer": "💻", "phone": "📱",
        "email": "📧", "envelope": "✉️", "calendar": "📅", "clock": "🕒", "hourglass": "⌛", "bell": "🔔", "mute": "🔇",
        "speaker": "🔊", "camera": "📷", "tv": "📺", "movie": "🎬", "music": "🎵", "headphones": "🎧", "art": "🎨",
        "chart": "📈", "chart_down": "📉", "moneybag": "💰", "dollar": "💵", "gem": "💎", "package": "📦", "house": "🏠",
        "office": "🏢", "hospital": "🏥", "flag": "🚩", "checkered_flag": "🏁", "arrow_right": "➡️", "arrow_left": "⬅️",
        "arrow_up": "⬆️", "arrow_down": "⬇️", "recycle": "♻️", "infinity": "♾️", "copyright": "©️", "registered": "®️",
        "tm": "™️", "zzz": "💤", "wave_dash": "〰️", "hundred": "💯", "sos": "🆘", "new": "🆕", "free": "🆓", "ok": "🆗",
    ]
}

/// Ready snippet sets (H-A7.43, H-A7.44), our own content. Each is added as a new group the user can edit.
public enum SnippetLibrary {
    public struct Set: Identifiable, Sendable {
        public var id: String { name }
        public let name: String
        public let note: String
        public let snippets: [(String, String)]
        /// Options for the whole group (autocorrect expands after a word ends, keeping the ending).
        public let options: SnippetOptions
    }

    static var afterEnding: SnippetOptions { var o = SnippetOptions(); o.expandWhen = .afterEnding; o.keepEnding = true; return o }

    public static let sets: [Set] = [
        Set(name: "Symbols", note: "Typographic symbols after a semicolon, e.g. ;tm → ™", snippets: [
            (";tm", "™"), (";c", "©"), (";r", "®"), (";deg", "°"), (";eur", "€"), (";gbp", "£"), (";yen", "¥"), (";cent", "¢"),
            (";para", "¶"), (";sect", "§"), (";dag", "†"), (";mid", "·"), (";bul", "•"), (";ell", "…"), (";em", "—"), (";en", "–"),
            (";x", "×"), (";div", "÷"), (";pm", "±"), (";ne", "≠"), (";le", "≤"), (";ge", "≥"), (";approx", "≈"), (";inf", "∞"),
            (";half", "½"), (";third", "⅓"), (";quarter", "¼"), (";micro", "µ"), (";check", "✓"), (";cross", "✗"), (";star", "★"),
            (";lq", "“"), (";rq", "”"), (";lsq", "‘"), (";rsq", "’"), (";laq", "«"), (";raq", "»"), (";nbsp", "\u{00A0}"),
        ], options: SnippetOptions()),
        Set(name: "Arrows", note: "Arrows from ASCII pictures, e.g. -> → →", snippets: [
            ("->", "→"), ("<-", "←"), ("<->", "↔"), ("=>", "⇒"), ("<=>", "⇔"), ("^|", "↑"), ("v|", "↓"), ("~>", "↝"),
        ], options: { var o = SnippetOptions(); o.wordStart = .anywhere; return o }()),
        Set(name: "Mac key symbols", note: "Key symbols for writing about shortcuts, e.g. ;cmd → ⌘", snippets: [
            (";cmd", "⌘"), (";opt", "⌥"), (";ctrl", "⌃"), (";shift", "⇧"), (";caps", "⇪"), (";ret", "↩"), (";enter", "⌤"),
            (";tab", "⇥"), (";esc", "⎋"), (";del", "⌫"), (";fdel", "⌦"), (";eject", "⏏"), (";apple", "\u{F8FF}"), (";fn", "fn"),
        ], options: SnippetOptions()),
        Set(name: "Markdown", note: "Markdown pieces with the cursor placed inside", snippets: [
            (";link", "[{cursor}]({clipboard})"), (";img", "![{cursor}]({clipboard})"), (";code", "```\n{cursor}\n```"),
            (";bold", "**{cursor}**"), (";ital", "_{cursor}_"), (";todo", "- [ ] "), (";done", "- [x] "),
            (";table", "| {cursor} |  |\n|---|---|\n|  |  |"), (";quote", "> "), (";hr", "\n---\n"),
        ], options: SnippetOptions()),
        Set(name: "HTML", note: "HTML pieces with the cursor placed inside", snippets: [
            (";a", "<a href=\"{clipboard}\">{cursor}</a>"), (";p", "<p>{cursor}</p>"), (";div", "<div>{cursor}</div>"),
            (";span", "<span>{cursor}</span>"), (";ul", "<ul>\n  <li>{cursor}</li>\n</ul>"), (";li", "<li>{cursor}</li>"),
            (";img", "<img src=\"{clipboard}\" alt=\"{cursor}\">"), (";br", "<br>"), (";cmt", "<!-- {cursor} -->"),
        ], options: SnippetOptions()),
        Set(name: "Dates", note: "Today's date and time in several forms", snippets: [
            (";date", "{date}"), (";iso", "{date:yyyy-MM-dd}"), (";time", "{time}"), (";now", "{datetime}"),
            (";tomorrow", "{date+1d:yyyy-MM-dd}"), (";yesterday", "{date-1d:yyyy-MM-dd}"), (";nextweek", "{date+1w:yyyy-MM-dd}"),
            (";day", "{date:EEEE}"), (";stamp", "{date:yyyyMMdd-HHmmss}"),
        ], options: SnippetOptions()),
        Set(name: "Autocorrect (English)", note: "Common English typing slips, fixed after the word ends", snippets: autocorrect,
            options: afterEnding),
    ]

    /// Common English misspellings and slips, a short list we wrote.
    static let autocorrect: [(String, String)] = [
        ("teh", "the"), ("adn", "and"), ("taht", "that"), ("thta", "that"), ("hte", "the"), ("tihs", "this"), ("waht", "what"),
        ("wiht", "with"), ("whit", "with"), ("htis", "this"), ("ahve", "have"), ("hvae", "have"), ("becuase", "because"),
        ("beacuse", "because"), ("becasue", "because"), ("recieve", "receive"), ("recieved", "received"), ("beleive", "believe"),
        ("acheive", "achieve"), ("wierd", "weird"), ("thier", "their"), ("freind", "friend"), ("seperate", "separate"),
        ("definately", "definitely"), ("definatly", "definitely"), ("occured", "occurred"), ("occurence", "occurrence"),
        ("untill", "until"), ("wich", "which"), ("whcih", "which"), ("goverment", "government"), ("enviroment", "environment"),
        ("accomodate", "accommodate"), ("adress", "address"), ("calender", "calendar"), ("commited", "committed"),
        ("embarass", "embarrass"), ("existance", "existence"), ("foriegn", "foreign"), ("gaurd", "guard"), ("happend", "happened"),
        ("immediatly", "immediately"), ("independant", "independent"), ("knowlege", "knowledge"), ("liason", "liaison"),
        ("libary", "library"), ("maintainance", "maintenance"), ("neccessary", "necessary"), ("necesary", "necessary"),
        ("noticable", "noticeable"), ("ocassion", "occasion"), ("persistant", "persistent"), ("posession", "possession"),
        ("prefered", "preferred"), ("publically", "publicly"), ("realy", "really"), ("reccomend", "recommend"),
        ("recomend", "recommend"), ("refered", "referred"), ("relevent", "relevant"), ("religous", "religious"),
        ("succesful", "successful"), ("sucessful", "successful"), ("supercede", "supersede"), ("suprise", "surprise"),
        ("tommorow", "tomorrow"), ("tomorow", "tomorrow"), ("tounge", "tongue"), ("truely", "truly"), ("unforseen", "unforeseen"),
        ("wether", "whether"), ("whereever", "wherever"), ("writting", "writing"), ("youre", "you're"), ("dont", "don't"),
        ("doesnt", "doesn't"), ("didnt", "didn't"), ("cant", "can't"), ("wont", "won't"), ("isnt", "isn't"), ("wasnt", "wasn't"),
        ("couldnt", "couldn't"), ("shouldnt", "shouldn't"), ("wouldnt", "wouldn't"), ("havent", "haven't"), ("thats", "that's"),
        ("whats", "what's"), ("im", "I'm"), ("ive", "I've"), ("i", "I"), ("alot", "a lot"), ("aswell", "as well"),
        ("infact", "in fact"), ("incase", "in case"), ("everytime", "every time"), ("eachother", "each other"),
        ("allready", "already"), ("alright", "all right"), ("arguement", "argument"), ("begining", "beginning"),
        ("buisness", "business"), ("collegue", "colleague"), ("comming", "coming"), ("completly", "completely"),
        ("concious", "conscious"), ("decison", "decision"), ("diffrent", "different"), ("dissapear", "disappear"),
        ("dissapoint", "disappoint"), ("excercise", "exercise"), ("finaly", "finally"), ("fourty", "forty"), ("futher", "further"),
        ("grammer", "grammar"), ("guarentee", "guarantee"), ("harrass", "harass"), ("hieght", "height"), ("humourous", "humorous"),
        ("intresting", "interesting"), ("jist", "gist"), ("lenght", "length"), ("lisence", "licence"), ("mispell", "misspell"),
        ("mischevious", "mischievous"), ("naturaly", "naturally"), ("ninty", "ninety"), ("oppurtunity", "opportunity"),
        ("paralell", "parallel"), ("peice", "piece"), ("percieve", "perceive"), ("pharoah", "pharaoh"), ("posible", "possible"),
        ("probaly", "probably"), ("prononciation", "pronunciation"), ("questionaire", "questionnaire"), ("remeber", "remember"),
        ("resistence", "resistance"), ("rythm", "rhythm"), ("sieze", "seize"), ("similiar", "similar"), ("sincerly", "sincerely"),
        ("speach", "speech"), ("stregth", "strength"), ("strenght", "strength"), ("tatoo", "tattoo"), ("threshhold", "threshold"),
        ("tyrany", "tyranny"), ("usualy", "usually"), ("vaccum", "vacuum"), ("visable", "visible"), ("wendsday", "Wednesday"),
        ("yeild", "yield"), ("abscence", "absence"), ("acommodate", "accommodate"), ("aquire", "acquire"), ("basicly", "basically"),
    ]
}
