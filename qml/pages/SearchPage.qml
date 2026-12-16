import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Search across every add-on catalog that supports it, plus browsing:
// Filmes / Séries, Mais vistos / Melhor avaliados / Novidades, and the
// categories (Ação, Comédia...). With nothing typed, the rows are the
// chosen category; with a name, the results follow the same filters.
FocusScope {
    id: page
    property var groups: []
    property bool searching: false
    property bool thinking: false       // waiting for the AI
    property string aiError: ""
    property string understood: ""      // what Jimmy understood, without the AI

    readonly property string cinemeta: "https://v3-cinemeta.strem.io/manifest.json"
    // Filters.
    property string type: ""            // "", "movie", "series"
    property string sort: "top"         // "top", "imdbRating", "year"
    property string genre: ""           // "" = every category
    readonly property var genreList: ["Action", "Adventure", "Animation", "Comedy", "Crime", "Documentary",
                                      "Drama", "Family", "Fantasy", "History", "Horror", "Mystery", "Romance",
                                      "Sci-Fi", "Thriller", "War", "Western", "Biography", "Sport"]
    readonly property bool typing: field.text.trim().length >= 2
    function genreName(g) { return I18n.s["genre_" + g] || g }
    function typeName(t) { return t === "movie" ? I18n.s.movies : I18n.s.series }

    // ---------------------------------------------------------- browsing
    // The rows with nothing typed: the chosen order, type and category.
    readonly property var browseRows: {
        var types = type ? [type] : ["movie", "series"]
        var sortName = sort === "top" ? I18n.s.cat_top : sort === "imdbRating" ? I18n.s.searchBest : I18n.s.searchNew
        var rows = []
        if (sort === "year") {
            // News: this year and the last two, per type (no category filter).
            var y = new Date().getFullYear()
            for (var k = 0; k < 3; ++k)
                types.forEach(function(t) {
                    rows.push({ kind: "catalog", addon: page.cinemeta, type: t, id: "year", genre: String(y - k),
                                title: String(y - k) + " · " + page.typeName(t) })
                })
            return rows
        }
        if (genre) {
            types.forEach(function(t) {
                rows.push({ kind: "catalog", addon: page.cinemeta, type: t, id: sort, genre: genre,
                            title: page.genreName(genre) + " · " + sortName + " · " + page.typeName(t) })
            })
            return rows
        }
        types.forEach(function(t) {
            rows.push({ kind: "catalog", addon: page.cinemeta, type: t, id: sort, genre: "",
                        title: sortName + " · " + page.typeName(t) })
        })
        // Then every category, for the first type chosen.
        genreList.forEach(function(g) {
            rows.push({ kind: "catalog", addon: page.cinemeta, type: types[0], id: sort, genre: g,
                        title: page.genreName(g) + " · " + page.typeName(types[0]) })
        })
        return rows
    }

    // The results of a name, with the same filters: the type, and the order.
    readonly property var shownGroups: {
        var out = []
        for (var i = 0; i < groups.length; ++i) {
            var g = groups[i]
            if (!g.ai && type && g.type !== type) continue
            var items = (g.items || []).filter(function(m) {
                return (!page.type || !m.type || m.type === page.type)
                       && (!page.genre || !m.genres || m.genres.indexOf(page.genre) >= 0 || g.ai)
            })
            if (!g.ai && sort === "imdbRating")
                items = items.slice().sort(function(a, b) { return (parseFloat(b.imdbRating) || 0) - (parseFloat(a.imdbRating) || 0) })
            else if (!g.ai && sort === "year")
                items = items.slice().sort(function(a, b) { return (parseInt(b.releaseInfo || b.year) || 0) - (parseInt(a.releaseInfo || a.year) || 0) })
            if (!items.length) continue
            var c = {}
            for (var key in g) c[key] = g[key]
            c.items = items
            out.push(c)
        }
        return out
    }
    readonly property var model: typing || jimmy ? shownGroups : browseRows

    // ---------------------------------------------- Jimmy, with or without AI
    // "What do you feel like watching?": the AI's list goes first.
    property string aiAsked: ""
    function askAi(auto) {
        var q = field.text.trim()
        if (q.length < 3 || q === aiAsked) return
        aiAsked = q
        thinking = true
        aiError = ""
        understood = ""
        if (!Ai.enabled) { localSuggest(q, auto); return }
        Ai.suggest(q, function(r) {
            if (page.aiAsked !== q) return          // a newer request took over
            if (!r.ok) {
                // The AI failed: Jimmy understands what he can himself.
                if (page.localSuggest(q, auto)) return
                page.thinking = false
                if (!(auto && r.error === "none" && page.groups.length)) page.aiError = I18n.s["aiError_" + r.error] || I18n.s.aiError_network
                return
            }
            page.thinking = false
            page.showPicks(r.title || q, r.items, auto)
        })
    }
    function showPicks(title, items, auto) {
        var rest = page.jimmy ? [] : page.groups.filter(function(g) { return !g.ai })
        page.groups = [{ kind: "preset", ai: true, items: items, name: title, type: "" }].concat(rest)
        results.currentIndex = 0
        if (!auto || !field.activeFocus) results.forceActiveFocus()
    }

    // What a request asks for, read from its words: the type, the category,
    // the years and the order. {} when nothing is recognised.
    function understand(q) {
        var t = q.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "")
        var r = {}
        if (/\b(filme|filmes|movie|movies|pelicula|peliculas|film|films)\b/.test(t)) r.type = "movie"
        if (/\b(serie|series|show|shows|temporada|temporadas)\b/.test(t)) r.type = r.type ? "" : "series"
        var g = [
            ["Animation", /anima|desenhos|cartoon|dibujos|pixar/],
            ["Comedy", /comedi|comedy|rir|engracad|divertid|humor|gracios|drole/],
            ["Family", /famil|infantil|criancas|miudos|kids|ninos|enfant/],
            ["Horror", /terror|horror|medo|assustador|miedo|peur|zombi/],
            ["Sci-Fi", /ficcao cientifica|sci.?fi|ciencia ficcion|science.fiction|espaco|extraterrest|aliens?|futurist|robos?/],
            ["Romance", /romanc|romant|amor|love|amour/],
            ["Thriller", /suspense|thriller|tensao/],
            ["Mystery", /misterio|mystery|detetive|detective|policial/],
            ["Crime", /crime|mafia|gangster|assalto|heist|criminal/],
            ["Action", /acao|accao|action|accion|porrada|explos/],
            ["Adventure", /aventura|adventure|aventure/],
            ["Fantasy", /fantasia|fantasy|magia|dragoes|dragons/],
            ["Documentary", /document/],
            ["War", /guerra|war\b|guerre|militar/],
            ["History", /histori|epoca|historic/],
            ["Western", /western|cowboy|faroeste/],
            ["Biography", /biografi|biopic|vida real|historia verdadeira|true story/],
            ["Sport", /desport|futebol|sport|deporte/],
            ["Drama", /drama/]
        ]
        for (var i = 0; i < g.length; ++i) if (g[i][1].test(t)) { r.genre = g[i][0]; break }
        var dec = t.match(/anos? ?(\d0)\b|\b(\d0)s\b|\b(19|20)(\d)0s\b|anos (19|20)(\d)0\b|decada de (\d0)/)
        var yr = t.match(/\b(19[2-9]\d|20[0-3]\d)\b/)
        if (dec) {
            var d = dec[1] || dec[2] || dec[7]
            var from = d ? (parseInt(d) >= 30 ? 1900 : 2000) + parseInt(d)
                         : parseInt((dec[3] || dec[5]) + (dec[4] || dec[6]) + "0")
            r.from = from; r.to = from + 9
        } else if (yr) { r.from = r.to = parseInt(yr[1]) }
        var now = new Date().getFullYear()
        if (/recente|novo|novidade|este ano|ultim|new|latest|estreia/.test(t)) { r.from = r.from || now - 1; r.to = r.to || now; r.sort = "year" }
        if (/melhor|bem avaliad|classic|obra.prima|best|top rated|imperdi/.test(t)) r.sort = "imdbRating"
        if (/mais vist|popular|famos|toda a gente|trending|em alta/.test(t)) r.sort = "top"
        return r
    }
    function understoodText(r) {
        var p = []
        if (r.genre) p.push(genreName(r.genre))
        if (r.type) p.push(typeName(r.type))
        if (r.from) p.push(r.from === r.to ? String(r.from) : r.from + "–" + r.to)
        if (r.sort === "imdbRating") p.push(I18n.s.searchBest)
        else if (r.sort === "top") p.push(I18n.s.cat_top)
        else if (r.sort === "year") p.push(I18n.s.searchNew)
        return p.join(" · ")
    }
    // Jimmy's picks without the AI: Cinemeta's catalogs, filtered by what
    // the request says. False when nothing was understood.
    // "Parecido com Inception", "como o Breaking Bad", "tipo Shrek": the
    // title named, then titles of its kind. False when no title is named.
    function likeSuggest(q, auto) {
        var m = q.match(/(?:parecid[oa]s?|semelhantes?|similar(?:es)?|ao estilo|estilo|tipo|como)\s+(?:a|ao|com|de|do|da|o|a|os|as|the|to|a)?\s*(.{2,})$/i)
                || q.match(/(?:like|similar to)\s+(.{2,})$/i)
        if (!m) return false
        var name = m[1].replace(/[?!.«»"]+/g, "").trim()
        if (name.length < 2) return false
        var done = false
        Addons.search(name, function(g) {
            if (done || page.aiAsked !== q || !g.items) return
            var hit = g.items.filter(function(x) { return x.type === "movie" || x.type === "series" })[0]
            if (!hit) return
            done = true
            page.understood = I18n.s.jimmyLike.replace("%1", hit.name)
            Addons.recommendFor(hit.type, hit.id, [hit.id], function(rec) {
                if (page.aiAsked !== q) return
                page.thinking = false
                var items = (rec && rec.items || []).slice(0, 40)
                if (!items.length) { page.aiError = I18n.s.aiError_none; return }
                page.showPicks(page.understood, [hit].concat(items), auto)
            })
        })
        // No answer at all after a while: say so.
        likeTimeout.q = q
        likeTimeout.restart()
        return true
    }
    Timer {
        id: likeTimeout
        property string q: ""
        interval: 12000
        onTriggered: if (page.aiAsked === q && page.thinking) { page.thinking = false; page.aiError = I18n.s.aiError_none }
    }

    // Subjects Jimmy knows without an AI ("filme de cães", "séries de
    // piratas"): the words to look for in titles, in English (the catalogs'
    // titles) and Portuguese, and for the subjects asked most, well-known
    // titles about it (they come first: a word in a title can mislead, as
    // "Wag the Dog"). The first subject that fits the request wins.
    readonly property var topics: [
        [/\b(caes?|cao|caezinhos?|cachorr|perros?|chiens?|dogs?|puppy|puppies|lassie|beethoven)/, ["dog", "dogs", "puppy", "cão"], ["Hachi: A Dog's Tale", "Marley & Me", "A Dog's Purpose", "A Dog's Journey", "A Dog's Way Home", "Beethoven", "Lassie", "Bolt", "Togo", "Balto", "Eight Below", "Turner & Hooch", "101 Dalmatians", "Lady and the Tramp", "The Call of the Wild", "Hotel for Dogs", "Snow Dogs", "Air Bud", "Isle of Dogs", "Red Dog", "The Art of Racing in the Rain", "Cats & Dogs", "Scooby-Doo", "Clifford"]],
        [/\b(gat[oa]s?|gatinh|gatos?|chats?|cats?|kitten)/, ["cat", "cats", "kitten"], ["Garfield", "Puss in Boots", "The Aristocats", "A Street Cat Named Bob", "Kedi", "Cats & Dogs", "The Cat in the Hat", "Flow"]],
        [/\b(cavalos?|caballos?|chevaux|horses?|ponei|pony)/, ["horse", "pony", "stallion"], ["Seabiscuit", "War Horse", "Spirit", "Black Beauty", "Secretariat", "Dreamer", "Hidalgo", "The Black Stallion", "The Horse Whisperer"]],
        [/\b(tubar|sharks?|tiburon|requin)/, ["shark"], ["Jaws", "The Meg", "The Shallows", "47 Meters Down", "Deep Blue Sea", "Sharknado", "Under Paris"]],
        [/\b(dinossaur|dinosaur|dinosaurio|jurassic)/, ["dinosaur", "dino"], ["Jurassic Park", "Jurassic World", "The Land Before Time", "The Good Dinosaur", "Walking with Dinosaurs", "Prehistoric Planet"]],
        [/\b(animais|animal|bichos|selva|zoo)/, ["animal", "jungle", "zoo", "wild"]],
        [/\b(urso|bears?|oso)/, ["bear", "paddington"]],
        [/\b(leao|leoes|lions?|leon)/, ["lion"]],
        [/\b(macaco|gorila|apes?|monkey|kong)/, ["ape", "apes", "kong", "monkey"]],
        [/\b(baleia|golfinho|whale|dolphin|pinguim|penguin)/, ["whale", "dolphin", "penguin"]],
        [/\b(lobo|lobos|wolf|wolves|lobisomem|werewolf)/, ["wolf", "werewolf"]],
        [/\b(natal|natalic|pai natal|christmas|navidad|noel)/, ["christmas", "santa", "natal"], ["Home Alone", "Elf", "The Grinch", "Love Actually", "The Polar Express", "Klaus", "The Holiday", "Arthur Christmas", "The Santa Clause", "A Christmas Carol", "Jingle All the Way", "Last Christmas", "Red One"]],
        [/\b(halloween|dia das bruxas)/, ["halloween"]],
        [/\b(vampir|dracula)/, ["vampire", "dracula", "twilight"]],
        [/\b(zombi|mortos.vivos|walking dead)/, ["zombie", "dead", "zombieland"]],
        [/\b(piratas?|pirates?)/, ["pirate", "pirates"]],
        [/\b(super.?heroi|superheroi|super.?hero|marvel|dc comics)/, ["avengers", "spider-man", "batman", "superman", "x-men", "iron man", "captain"]],
        [/\b(espia|espiao|espioes|agente secreto|spy|spies|007|james bond)/, ["spy", "bond", "mission: impossible", "agent", "kingsman"]],
        [/\b(carros?\b|corridas?\b|cars?\b|racing|formula ?1\b|f1\b)/, ["cars", "racing", "race", "fast", "drive", "rush"]],
        [/\b(robos?|robots?|androide|cyborg)/, ["robot", "robots", "terminator", "android"]],
        [/\b(extraterrest|alien|ovni|ufo|marcianos?)/, ["alien", "aliens", "invasion", "e.t."]],
        [/\b(fantasmas?|assombrad|ghosts?|haunted|espiritos?)/, ["ghost", "haunted", "haunting", "conjuring"]],
        [/\b(bruxas?|feitic|witch)/, ["witch", "witches"]],
        [/\b(prisao|cadeia|prisioneir|prison|carcel)/, ["prison", "escape", "jail"]],
        [/\b(escola|liceu|colegio|universidade|school|college)/, ["school", "high school", "college", "academy"]],
        [/\b(futebol|football|soccer)/, ["football", "soccer", "goal"]],
        [/\b(boxe|boxing|lutas?|luta livre|artes marciais|karate|kung.?fu)/, ["boxing", "fight", "rocky", "karate", "kung fu"]],
        [/\b(basquete|basket)/, ["basketball", "basket"]],
        [/\b(musica|musical|cantor|cantora|bandas?|rock|concerto)/, ["music", "musical", "band", "rock", "singer"]],
        [/\b(danca|dancar|dance|ballet|bailarin)/, ["dance", "dancing", "ballet", "step up"]],
        [/\b(comida|cozinh|chef|restaurante|food)/, ["chef", "food", "kitchen", "cook"]],
        [/\b(viage(m|ns) no tempo|time travel)/, ["time", "back to the future", "looper"]],
        [/\b(ilha|ilhas|island|naufrag)/, ["island", "cast away", "lost"]],
        [/\b(mar|oceano|submarin|ocean|sea)\b/, ["ocean", "sea", "submarine", "titanic"]],
        [/\b(avi(ao|oes)|pilotos?|aviacao|plane|airplane|flight)/, ["plane", "flight", "pilot", "top gun"]],
        [/\b(comboios?|trains?|tren)\b/, ["train", "express"]],
        [/\b(policias?|detetives?|cops?|police)/, ["cop", "police", "detective"]],
        [/\b(advogad|tribunal|julgamento|lawyer|courtroom)/, ["lawyer", "court", "trial", "justice"]],
        [/\b(medic[oa]s?|hospital|doctors?|enfermeir)/, ["doctor", "hospital", "nurse"]],
        [/\b(casamento|noiva|wedding)/, ["wedding", "bride"]],
        [/\b(bebes?|baby|babies|gravidez)/, ["baby", "babies"]],
        [/\b(princesas?|princess|reis?|rainhas?|queen|king)/, ["princess", "queen", "king", "crown"]],
        [/\b(cavaleiros?|medieval|knights?|castelos?)/, ["knight", "kingdom", "castle", "king arthur"]],
        [/\b(samurai|ninja)/, ["samurai", "ninja"]],
        [/\b(cowboys?|velho oeste|faroeste)/, ["west", "cowboy", "gun"]],
        [/\b(apocalips|fim do mundo|pos.apocal|apocalypse)/, ["apocalypse", "end of the world", "last", "survivor"]],
        [/\b(catastrofe|desastre|terramoto|tornado|vulcao|disaster)/, ["disaster", "earthquake", "tornado", "volcano", "twister"]],
        [/\b(montanha|alpinis|everest|escalada)/, ["mountain", "everest", "climb"]],
        [/\b(roubos?|assaltos?|golpe|heist)/, ["heist", "robbery", "ocean's", "money heist"]]
    ]
    function topicOf(q) {
        var words = q.split(/\s+/)
        for (var i = 0; i < topics.length; ++i) {
            var t = q.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "")
            if (!topics[i][0].test(t)) continue
            // The user's own word for it, for the list's name.
            var word = ""
            for (var w = 0; w < words.length && !word; ++w) {
                var n = words[w].toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^a-z0-9]/g, "")
                if (n.length > 2 && topics[i][0].test(n)) word = words[w].replace(/[?!.,«»"]+/g, "")
            }
            return { terms: topics[i][1], titles: topics[i][2] || [], word: word }
        }
        return null
    }
    // A subject: titles that have it in their name, from every add-on's
    // search, kept to the type and the years asked.
    function topicSuggest(q, r, topic, auto) {
        var types = r.type ? [r.type] : ["movie", "series"]
        var label = topic.word ? topic.word.charAt(0).toUpperCase() + topic.word.slice(1) : ""
        var rest = understoodText({ type: r.type, from: r.from, to: r.to })
        understood = [label, rest].filter(function(x) { return x }).join(" · ")
        // Known titles first (each its own search), then the words.
        var queries = topic.titles.map(function(x) { return { q: x, known: true } })
                      .concat(topic.terms.map(function(x) { return { q: x, known: false } }))
        var buckets = queries.map(function() { return [] })
        var seen = {}
        function plain(x) { return String(x || "").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^a-z0-9]+/g, " ").trim() }
        function inRange(m) {
            if (!r.from) return true
            var y = parseInt(String(m.releaseInfo || m.year || "").substring(0, 4))
            return y >= r.from && y <= r.to
        }
        queries.forEach(function(qq, k) {
            var want = plain(qq.q)
            // "Hachi: A Dog's Tale": searched as "Hachi", matched whole.
            Addons.search(qq.known ? qq.q.split(":")[0] : qq.q, function(g) {
                if (page.aiAsked !== q || !g.items) return
                g.items.forEach(function(m) {
                    if (!m || !m.id || seen[m.id] || types.indexOf(m.type) < 0 || !inRange(m)) return
                    // Only what really has it in its name (searches are loose);
                    // a known title: its first match only (not every sequel).
                    var name = plain(m.name)
                    if (qq.known ? (name + " ").indexOf(want + " ") !== 0 || buckets[k].length >= 2
                                 : (" " + name + " ").indexOf(" " + want) < 0) return
                    seen[m.id] = true
                    buckets[k].push(m)
                })
                topicWait.restart()
            })
        })
        topicWait.q = q
        var finished = false
        topicWait.done = function() {
            if (page.aiAsked !== q || finished) return
            finished = true
            page.thinking = false
            // Known titles in their order, then the rest best rated first.
            var items = [], rest = []
            buckets.forEach(function(b, k) {
                if (queries[k].known) items = items.concat(b)
                else rest = rest.concat(b)
            })
            rest.sort(function(a, c) { return (parseFloat(c.imdbRating) || 0) - (parseFloat(a.imdbRating) || 0) })
            items = items.concat(rest)
            if (!items.length) { page.aiError = I18n.s.aiError_none; return }
            page.showPicks(page.understood, items.slice(0, 60), auto)
        }
        topicWait.restart()
        topicCap.restart()
        return true
    }
    Timer {
        id: topicWait
        property string q: ""
        property var done: null
        interval: 1800     // the add-ons answer one by one: a pause means they are done
        onTriggered: { topicCap.stop(); if (done) done() }
    }
    Timer {
        id: topicCap
        interval: 9000
        onTriggered: { topicWait.stop(); if (topicWait.done) topicWait.done() }
    }

    function localSuggest(q, auto) {
        var r = understand(q)
        var topic = topicOf(q)
        if (topic && !/(?:parecid[oa]s?|semelhantes?|similar|ao estilo|like)\s/i.test(q))
            return topicSuggest(q, r, topic, auto)
        if (!r.genre && !r.from && !r.sort) {
            if (likeSuggest(q, auto)) return true
            // Not understood: say what Jimmy without an AI can do.
            thinking = false
            if (!auto || page.jimmy) aiError = I18n.s.jimmyFreeHint
            return false
        }
        understood = understoodText(r)
        var types = r.type ? [r.type] : ["movie", "series"]
        var jobs = []
        if (r.from && !r.genre) {
            // Years only: the year catalog, year by year (newest first).
            for (var y = Math.min(r.to, new Date().getFullYear()); y >= r.from && jobs.length < 12; --y)
                types.forEach(function(t) { jobs.push({ type: t, id: "year", genre: String(y), skip: 0 }) })
        } else {
            var id = r.sort === "imdbRating" ? "imdbRating" : "top"
            // A decade far back needs more pages to find enough of it.
            var pages = r.from ? 4 : 1
            types.forEach(function(t) {
                for (var s = 0; s < pages; ++s) jobs.push({ type: t, id: id, genre: r.genre || "", skip: s * 100 })
            })
        }
        var found = {}, order = [], left = jobs.length
        function inRange(m) {
            if (!r.from) return true
            var y = parseInt(String(m.releaseInfo || m.year || "").substring(0, 4))
            return y >= r.from && y <= r.to
        }
        function done() {
            if (page.aiAsked !== q) return
            page.thinking = false
            var items = order.map(function(id) { return found[id] })
            if (r.sort === "imdbRating")
                items.sort(function(a, b) { return (parseFloat(b.imdbRating) || 0) - (parseFloat(a.imdbRating) || 0) })
            if (!items.length) { page.aiError = I18n.s.aiError_none; return }
            page.showPicks(page.understood, items.slice(0, 60), auto)
        }
        jobs.forEach(function(j) {
            var answered = false
            Addons.loadCatalogGenre(page.cinemeta, j.type, j.id, j.skip, j.genre, function(list) {
                (list || []).forEach(function(m) {
                    if (!found[m.id] && inRange(m)) { found[m.id] = m; order.push(m.id) }
                })
                // The first page may answer twice (disk, then network).
                if (!answered) { answered = true; if (--left === 0) done() }
            })
        })
        return true
    }

    // A name ("Inception") or a request ("comédias dos anos 90 em família")?
    // Requests also go to Jimmy on their own, written or spoken.
    function looksLikeRequest(q) {
        var words = q.trim().split(/\s+/).filter(function(w) { return w }).length
        return words >= 4 || (words >= 2 && /(apetece|quero|algo|parecid|tipo|sobre|anos ?\d0|para ver|filmes? de|s[ée]ries? de|que (seja|tenha|n[ãa]o)|com |sem |recomend|sugere|melhores|mais vist|engra[çc]ad|assustador|rom[âa]ntic|infantil|fam[íi]lia|terror|com[ée]dia)/i.test(q))
    }
    Timer {
        id: aiTimer
        interval: 1500   // once the typing (or dictation) stops
        onTriggered: if (page.jimmy ? field.text.trim().length >= 3 : page.looksLikeRequest(field.text)) page.askAi(true)
    }
    // The 🔍 key (or "Falar e procurar" on the phone): start over.
    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Search) {
            field.text = ""; aiAsked = ""; groups = []; aiError = ""; understood = ""; thinking = false; jimmy = false
            field.forceActiveFocus()
            event.accepted = true
        }
    }

    Component.onCompleted: field.forceActiveFocus()

    function run() {
        var q = field.text.trim()
        groups = groups.filter(function(g) { return g.ai })
        if (q.length < 2) return
        searching = true
        doneTimer.restart()
        Addons.search(q, function(g) {
            if (field.text.trim() !== q) return
            if (!g.items || !g.items.length) return
            // Jimmy's picks first, then films, series, and the rest (channels…).
            function rank(x) { return x.ai ? 0 : x.type === "movie" ? 1 : x.type === "series" ? 2 : 3 }
            var list = page.groups.concat([{ kind: "preset", items: g.items, name: g.name, type: g.type }])
            page.groups = list.map(function(x, i) { return { x: x, i: i } })
                              .sort(function(a, b) { return (rank(a.x) - rank(b.x)) || (a.i - b.i) })
                              .map(function(o) { return o.x })
        })
    }
    Timer { id: debounce; interval: 700; onTriggered: page.run() }
    Timer { id: doneTimer; interval: 8000; onTriggered: page.searching = false }

    // Two ways in: the normal search (names), and "Pergunta ao Jimmy",
    // where you say what you feel like and Jimmy picks.
    property bool jimmy: false
    function setJimmy(on) {
        jimmy = on
        aiError = ""
        field.forceActiveFocus()
    }

    TextField {
        id: field
        x: Theme.px(60); y: Theme.px(50)
        width: parent.width - Theme.px(120)
        height: Theme.px(80)
        placeholderText: page.jimmy ? I18n.s.jimmyPlaceholder : I18n.s.searchHint
        placeholderTextColor: Theme.dim
        color: Theme.text
        font.pixelSize: page.jimmy ? Theme.fontNormal : Theme.fontLarge
        leftPadding: page.jimmy ? Theme.px(92) : Theme.px(80)
        selectByMouse: true
        background: Rectangle {
            radius: height / 2
            color: page.jimmy ? "#2a2340" : Theme.panel
            border.color: field.activeFocus ? Theme.focus : (page.jimmy ? Theme.accent : Theme.panel2)
            border.width: Theme.px(3)
            Behavior on color { ColorAnimation { duration: Theme.normal } }
            LineIcon {
                visible: !page.jimmy
                anchors { left: parent.left; leftMargin: Theme.px(30); verticalCenter: parent.verticalCenter }
                width: Theme.px(34); height: width
                name: "search"; color: Theme.dim
            }
            // Jimmy listens: his face at the start of the box.
            Image {
                visible: page.jimmy
                anchors { left: parent.left; leftMargin: Theme.px(14); verticalCenter: parent.verticalCenter }
                width: Theme.px(58); height: width
                source: "qrc:/PrivaTV/assets/jimmy-logo.png"
                sourceSize.width: 128; sourceSize.height: 128
                smooth: true; mipmap: true
            }
        }
        onTextChanged: {
            aiTimer.restart()
            if (!page.jimmy) debounce.restart()
            if (text.trim() === "") { page.aiAsked = ""; page.thinking = false; page.understood = ""; page.groups = [] }
        }
        // OK on the remote, or the keyboard's Enter / Go (phones send it this way).
        onAccepted: {
            aiTimer.stop()
            if (page.jimmy) { page.aiAsked = ""; page.askAi(false); return }
            debounce.stop(); page.run()
            if (page.looksLikeRequest(text)) page.askAi(true)
        }
        Keys.onDownPressed: askJimmy.forceActiveFocus()
    }

    // Small, under the box: "Não sabes o que ver? Pergunta ao Jimmy".
    Item {
        id: askJimmy
        anchors { left: field.left; leftMargin: Theme.px(26); top: field.bottom; topMargin: Theme.px(12) }
        width: askText.x + askText.implicitWidth; height: Math.max(askIcon.height, askText.implicitHeight) + Theme.px(6)
        readonly property bool lit: activeFocus || askMouse.containsMouse
        Image {
            id: askIcon
            visible: !page.jimmy
            width: visible ? Theme.px(30) : 0; height: Theme.px(30)
            anchors.verticalCenter: askText.verticalCenter
            source: "qrc:/PrivaTV/assets/jimmy-logo.png"
            sourceSize.width: 64; sourceSize.height: 64
            smooth: true; mipmap: true
        }
        Text {
            id: askText
            x: askIcon.width + (askIcon.visible ? Theme.px(10) : 0)
            text: page.jimmy ? "←  " + I18n.s.jimmyBack : I18n.s.askJimmy
            color: askJimmy.lit ? Theme.text : Theme.accent2
            font.pixelSize: Theme.fontSmall
            font.bold: askJimmy.lit
        }
        Rectangle {
            anchors { top: askText.bottom; left: askText.left }
            width: askJimmy.activeFocus ? askText.implicitWidth : 0
            height: Theme.px(2); color: Theme.focus
            Behavior on width { NumberAnimation { duration: Theme.normal } }
        }
        MouseArea { id: askMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: page.setJimmy(!page.jimmy) }
        Keys.onReturnPressed: page.setJimmy(!page.jimmy)
        Keys.onEnterPressed: page.setJimmy(!page.jimmy)
        Keys.onUpPressed: field.forceActiveFocus()
        Keys.onDownPressed: filters.focusFirst()
    }
    Text {
        id: aiHint
        // Phone: under the button, on up to three lines (it is cut short otherwise).
        x: Theme.phone ? field.x + Theme.px(8) : askJimmy.x + askJimmy.width + Theme.px(24)
        y: Theme.phone ? askJimmy.y + askJimmy.height + Theme.px(8) : askJimmy.y + (askJimmy.height - height) / 2
        width: Theme.phone ? field.width - Theme.px(16) : field.x + field.width - x
        wrapMode: Theme.phone ? Text.WordWrap : Text.NoWrap
        maximumLineCount: Theme.phone ? 3 : 1
        visible: page.jimmy || page.aiError !== "" || page.understood !== ""
        text: page.aiError !== "" ? "⚠ " + page.aiError
            : page.understood !== "" ? I18n.s.jimmyUnderstood + " " + page.understood
            : I18n.s.jimmyHint
        color: page.aiError !== "" ? Theme.accent2 : Theme.dim
        font.pixelSize: Theme.px(Theme.phone ? 22 : 17)
        elide: Text.ElideRight
    }

    // ---------------------------------------------------------- filters
    // Line 1: Tudo · Filmes · Séries   |   Mais vistos · Melhor avaliados · Novidades
    // Line 2: the categories, sliding along.
    FocusScope {
        id: filters
        // Phone: both lines run to the screen's edge and slide sideways.
        anchors { left: field.left; top: Theme.phone && aiHint.visible ? aiHint.bottom : askJimmy.bottom; topMargin: Theme.px(18)
                  right: Theme.phone ? page.right : field.right }
        height: line1Flick.height + Theme.px(12) + genres.height
        property int col1: 0
        function focusFirst() { var b = chips1.itemAt(col1); if (b) b.forceActiveFocus() }
        readonly property var opts1: [
            { k: "type", v: "", label: I18n.s.calendarAll },
            { k: "type", v: "movie", label: I18n.s.movies },
            { k: "type", v: "series", label: I18n.s.series },
            // (Phones may have no 🔥 ✨: a blank gap instead.)
            { k: "sort", v: "top", label: (Theme.phone ? "" : "🔥 ") + I18n.s.cat_top },
            { k: "sort", v: "imdbRating", label: "★ " + I18n.s.searchBest },
            { k: "sort", v: "year", label: (Theme.phone ? "" : "✨ ") + I18n.s.searchNew }
        ]
        Flickable {
            id: line1Flick
            width: parent.width
            height: line1.height
            contentWidth: line1.width + Theme.px(24)
            interactive: contentWidth > width
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            clip: true
        Row {
            id: line1
            spacing: Theme.px(10)
            Repeater {
                id: chips1
                model: filters.opts1
                TvButton {
                    required property var modelData
                    required property int index
                    text: modelData.label
                    selected: page[modelData.k] === modelData.v
                    onClicked: page[modelData.k] = modelData.v
                    onActiveFocusChanged: if (activeFocus) {
                        filters.col1 = index
                        // Keep the one with focus in view.
                        if (x < line1Flick.contentX) line1Flick.contentX = x
                        else if (x + width > line1Flick.contentX + line1Flick.width)
                            line1Flick.contentX = Math.min(line1Flick.contentWidth - line1Flick.width, x + width - line1Flick.width + Theme.px(24))
                    }
                    Keys.onLeftPressed: (event) => {
                        if (index > 0) chips1.itemAt(index - 1).forceActiveFocus()
                        else event.accepted = false
                    }
                    Keys.onRightPressed: if (index < chips1.count - 1) chips1.itemAt(index + 1).forceActiveFocus()
                    Keys.onUpPressed: askJimmy.forceActiveFocus()
                    Keys.onDownPressed: genres.forceActiveFocus()
                }
            }
        }
        }
        // The categories: OK picks one (again: all of them).
        ListView {
            id: genres
            anchors { top: line1Flick.bottom; topMargin: Theme.px(12); left: parent.left; right: parent.right }
            height: Theme.px(56)
            rightMargin: Theme.px(24)
            boundsBehavior: Flickable.StopAtBounds
            orientation: ListView.Horizontal
            spacing: Theme.px(8)
            clip: true
            opacity: page.sort === "year" ? 0.4 : 1
            model: [""].concat(page.genreList)
            // Phone: the finger moves it (no pulling back to the current one).
            highlightRangeMode: Theme.phone ? ListView.NoHighlightRange : ListView.ApplyRange
            preferredHighlightBegin: Theme.px(200)
            preferredHighlightEnd: width - Theme.px(200)
            highlightMoveDuration: Theme.normal
            keyNavigationEnabled: true
            delegate: Rectangle {
                required property string modelData
                required property int index
                readonly property bool on: page.genre === modelData
                readonly property bool lit: genres.activeFocus && ListView.isCurrentItem
                height: genres.height
                width: gText.implicitWidth + Theme.px(36)
                radius: height / 2
                color: on ? Theme.accent : lit ? Theme.panel2 : Theme.panel
                border.width: Theme.px(3)
                border.color: lit ? Theme.focus : "transparent"
                Text {
                    id: gText
                    anchors.centerIn: parent
                    text: modelData === "" ? I18n.s.searchAllGenres : page.genreName(modelData)
                    color: parent.on || parent.lit ? Theme.text : Theme.dim
                    font.pixelSize: Theme.fontSmall
                    font.bold: parent.on
                }
                MouseArea { anchors.fill: parent; onClicked: { genres.currentIndex = index; page.genre = modelData } }
            }
            Keys.onReturnPressed: page.genre = (page.genre === model[currentIndex] ? "" : model[currentIndex])
            Keys.onEnterPressed: page.genre = (page.genre === model[currentIndex] ? "" : model[currentIndex])
            Keys.onLeftPressed: (event) => { if (currentIndex > 0) currentIndex--; else event.accepted = false }
            Keys.onUpPressed: filters.focusFirst()
            Keys.onDownPressed: if (results.count) results.forceActiveFocus()
        }
    }

    ListView {
        id: results
        anchors { top: filters.bottom; topMargin: Theme.px(24); left: parent.left; leftMargin: Theme.px(60); right: parent.right; bottom: parent.bottom }
        model: page.model
        clip: true
        spacing: Theme.px(10)
        keyNavigationEnabled: true
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: 0
        preferredHighlightEnd: Theme.px(400)
        highlightMoveDuration: Theme.normal
        cacheBuffer: Theme.px(600)
        delegate: CatalogRow {
            width: results.width
            descriptor: modelData
            title: modelData.kind === "catalog" ? modelData.title
                 : modelData.ai ? I18n.s.jimmySuggests + " · " + modelData.name
                 : (I18n.s["cat_" + modelData.name] || modelData.name) + " · " + (modelData.type === "movie" ? I18n.s.movies : modelData.type === "series" ? I18n.s.series : modelData.type)
            focus: ListView.isCurrentItem
        }
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) currentIndex--
            else genres.forceActiveFocus()
        }
    }

    Text {
        anchors.centerIn: results
        width: results.width - Theme.px(60)
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        visible: page.thinking || (page.shownGroups.length === 0 && page.typing && !page.jimmy)
        text: page.thinking ? I18n.s.jimmyThinking : page.searching ? I18n.s.loading : I18n.s.noResults
        color: Theme.dim
        font.pixelSize: Theme.fontLarge
    }
}
