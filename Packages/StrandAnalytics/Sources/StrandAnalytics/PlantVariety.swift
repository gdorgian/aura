import Foundation

/// The plants a food's name says it holds, for "different plants this week". A plant is found by its whole word,
/// in English and in the app's language, and has one id however it is written: a cherry tomato is a tomato.
///
/// Only the plant itself counts. Juice, crisps, oil, jam, sweets and flavourings of a plant do not, nor do
/// refined grains, coffee and tea. A dish whose name says no plant ("moussaka") counts none: nothing is assumed.
public struct Plant: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable { case fruit, vegetable, wholegrain, legume, nut, seed, herb }

    public let id: String
    public let kind: Kind
    /// The words it is known by, per language; the first is its name.
    let words: [String: [String]]

    /// "Tomato", in `language` when the table has it, else in English.
    public func name(_ language: String) -> String {
        let name = words[language]?.first ?? words["en"]?.first ?? id
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    public static func == (a: Plant, b: Plant) -> Bool { a.id == b.id }

    // MARK: The table: id, kind, then the words in English, German, Spanish, Russian and Georgian.

    static let languages = ["en", "de", "es", "ru", "ka"]

    public static let all: [Plant] = table.split(separator: "\n").map { line in
        let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        var words: [String: [String]] = [:]
        for (i, language) in languages.enumerated() where f.count > i + 2 && !f[i + 2].isEmpty {
            words[language] = f[i + 2].components(separatedBy: ",")
        }
        return Plant(id: f[0], kind: Kind(rawValue: f[1])!, words: words)
    }

    public static let byId: [String: Plant] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static let table = """
    apple|fruit|apple|apfel,äpfel|manzana,manzanas|яблоко,яблоки|ვაშლი
    apricot|fruit|apricot|aprikose,aprikosen|albaricoque,albaricoques|абрикос,абрикосы|გარგარი
    avocado|fruit|avocado,guacamole|avocado,avocados|aguacate,aguacates|авокадо|ავოკადო
    banana|fruit|banana|banane,bananen|plátano,plátanos,banana,bananas|банан,бананы|ბანანი
    blackberry|fruit|blackberry|brombeere,brombeeren|mora,moras|ежевика|მაყვალი
    blueberry|fruit|blueberry|heidelbeere,heidelbeeren,blaubeere,blaubeeren|arándano,arándanos|черника,голубика|მოცვი
    cherry|fruit|cherry|kirsche,kirschen|cereza,cerezas|вишня,черешня|ალუბალი,ბალი
    coconut|fruit|coconut|kokosnuss,kokos|coco|кокос|ქოქოსი
    cranberry|fruit|cranberry|cranberry,cranberries|arándano rojo,arándanos rojos|клюква|შტოში
    currant|fruit|currant,blackcurrant,redcurrant|johannisbeere,johannisbeeren|grosella,grosellas|смородина|მოცხარი
    date|fruit|dates,medjool date|dattel,datteln|dátil,dátiles|финик,финики|ფინიკი
    fig|fruit|fig|feige,feigen|higo,higos|инжир|ლეღვი
    grape|fruit|grape,raisin,sultana|traube,trauben,weintraube,weintrauben,rosine,rosinen|uva,uvas,pasas|виноград,изюм|ყურძენი,ქიშმიში
    grapefruit|fruit|grapefruit|grapefruit,grapefruits|pomelo,pomelos|грейпфрут,грейпфруты|გრეიფრუტი
    kiwi|fruit|kiwi,kiwifruit|kiwi,kiwis|kiwi,kiwis|киви|კივი
    lemon|fruit|lemon|zitrone,zitronen|limón,limones|лимон,лимоны|ლიმონი
    lime|fruit|lime|limette,limetten|lima,limas|лайм,лаймы|ლაიმი
    mandarin|fruit|mandarin,clementine,tangerine,satsuma|mandarine,mandarinen,clementine,clementinen|mandarina,mandarinas,clementina,clementinas|мандарин,мандарины|მანდარინი
    mango|fruit|mango|mango,mangos|mango,mangos|манго|მანგო
    melon|fruit|melon,cantaloupe,honeydew|melone,melonen|melón,melones|дыня|ნესვი
    nectarine|fruit|nectarine|nektarine,nektarinen|nectarina,nectarinas|нектарин,нектарины|ნექტარინი
    olive|fruit|olive|olive,oliven|aceituna,aceitunas|оливки,маслины|ზეთისხილი
    orange|fruit|orange|orange,orangen,apfelsine,apfelsinen|naranja,naranjas|апельсин,апельсины|ფორთოხალი
    papaya|fruit|papaya|papaya,papayas|papaya,papayas|папайя|პაპაია
    passionfruit|fruit|passion fruit,passionfruit|passionsfrucht,maracuja|maracuyá|маракуйя|მარაკუია
    peach|fruit|peach|pfirsich,pfirsiche|melocotón,melocotones|персик,персики|ატამი
    pear|fruit|pear|birne,birnen|pera,peras|груша,груши|მსხალი
    persimmon|fruit|persimmon|kaki,kakis|caqui,caquis|хурма|ხურმა
    pineapple|fruit|pineapple|ananas|piña|ананас,ананасы|ანანასი
    plum|fruit|plum,prune|pflaume,pflaumen,zwetschge,zwetschgen|ciruela,ciruelas|слива,сливы,чернослив|ქლიავი
    pomegranate|fruit|pomegranate|granatapfel,granatäpfel|granada,granadas|гранат,гранаты|ბროწეული
    quince|fruit|quince|quitte,quitten|membrillo|айва|კომში
    raspberry|fruit|raspberry|himbeere,himbeeren|frambuesa,frambuesas|малина|ჟოლო
    strawberry|fruit|strawberry|erdbeere,erdbeeren|fresa,fresas|клубника|მარწყვი
    watermelon|fruit|watermelon|wassermelone,wassermelonen|sandía,sandías|арбуз,арбузы|საზამთრო
    artichoke|vegetable|artichoke|artischocke,artischocken|alcachofa,alcachofas|артишок,артишоки|არტიშოკი
    asparagus|vegetable|asparagus|spargel|espárrago,espárragos|спаржа|სატაცური
    aubergine|vegetable|aubergine,eggplant|aubergine,auberginen|berenjena,berenjenas|баклажан,баклажаны|ბადრიჯანი
    beetroot|vegetable|beetroot,beet|rote bete,rote beete|remolacha,remolachas|свёкла|ჭარხალი
    bellpepper|vegetable|bell pepper,sweet pepper,red pepper,green pepper,yellow pepper,capsicum,peppers|paprika,paprikas|pimiento,pimientos|болгарский перец,сладкий перец|ბულგარული წიწაკა
    broccoli|vegetable|broccoli|brokkoli|brócoli|брокколи|ბროკოლი
    brusselssprout|vegetable|brussels sprout|rosenkohl|coles de bruselas|брюссельская капуста|ბრიუსელის კომბოსტო
    cabbage|vegetable|cabbage,sauerkraut,coleslaw|kohl,weißkohl,rotkohl,sauerkraut|col,repollo|капуста|კომბოსტო
    carrot|vegetable|carrot|karotte,karotten,möhre,möhren|zanahoria,zanahorias|морковь|სტაფილო
    cauliflower|vegetable|cauliflower|blumenkohl|coliflor|цветная капуста|ყვავილოვანი კომბოსტო
    celery|vegetable|celery,celeriac|sellerie|apio|сельдерей|ნიახური
    chard|vegetable|chard|mangold|acelga,acelgas|мангольд|მანგოლდი
    corn|vegetable|corn,sweetcorn,popcorn|mais,popcorn|maíz,palomitas|кукуруза,попкорн|სიმინდი
    courgette|vegetable|courgette,zucchini|zucchini|calabacín,calabacines|кабачок,кабачки,цукини|ყაბაყი
    cucumber|vegetable|cucumber|gurke,gurken|pepino,pepinos|огурец,огурцы|კიტრი
    fennel|vegetable|fennel|fenchel|hinojo|фенхель|კამა ფენხელი
    garlic|vegetable|garlic|knoblauch|ajo|чеснок|ნიორი
    greenbean|vegetable|green bean,string bean,snap bean,runner bean|grüne bohnen|judías verdes|стручковая фасоль|მწვანე ლობიო
    kale|vegetable|kale|grünkohl|col rizada|кейл|კეილი
    leek|vegetable|leek|lauch,porree|puerro,puerros|лук порей|პრასი
    lettuce|vegetable|lettuce|kopfsalat,eisbergsalat|lechuga|листовой салат|სალათის ფურცელი
    mushroom|vegetable|mushroom,champignon|pilz,pilze,champignon,champignons|champiñón,champiñones,seta,setas|грибы,шампиньоны|სოკო
    okra|vegetable|okra|okra|okra|бамия|ბამია
    onion|vegetable|onion,shallot,spring onion,scallion|zwiebel,zwiebeln,schalotte,schalotten|cebolla,cebollas|лук|ხახვი
    parsnip|vegetable|parsnip|pastinake,pastinaken|chirivía,chirivías|пастернак|ძირთეთრა
    potato|vegetable|potato|kartoffel,kartoffeln|patata,patatas|картофель,картошка|კარტოფილი
    pumpkin|vegetable|pumpkin,squash,butternut squash|kürbis|calabaza|тыква|გოგრა
    radish|vegetable|radish|radieschen,rettich|rábano,rábanos|редис,редька|ბოლოკი
    rocket|vegetable|arugula,rucola,rocket|rucola|rúcula|руккола|რუკოლა
    spinach|vegetable|spinach|spinat|espinaca,espinacas|шпинат|ისპანახი
    sweetpotato|vegetable|sweet potato|süßkartoffel,süßkartoffeln|batata,batatas,boniato|батат|ტკბილი კარტოფილი
    tomato|vegetable|tomato,cherry tomato,plum tomato|tomate,tomaten,kirschtomaten|tomate,tomates|помидор,помидоры,томаты|პომიდორი
    turnip|vegetable|turnip|rübe,rüben|nabo,nabos|репа|თალგამი
    barley|wholegrain|barley|gerste,graupen|cebada|перловка,ячмень|ქერი
    brownrice|wholegrain|brown rice,wild rice|naturreis,vollkornreis,wildreis|arroz integral|бурый рис,коричневый рис|ყავისფერი ბრინჯი
    buckwheat|wholegrain|buckwheat|buchweizen|trigo sarraceno|гречка|წიწიბურა
    millet|wholegrain|millet|hirse|mijo|пшено|ფეტვი
    oat|wholegrain|oat,oatmeal,porridge|hafer,haferflocken,porridge|avena|овсянка,овсяные хлопья|შვრია
    quinoa|wholegrain|quinoa|quinoa|quinoa|киноа|კინოა
    rye|wholegrain|rye|roggen|centeno|рожь|ჭვავი
    spelt|wholegrain|spelt|dinkel|espelta|полба|ასლი
    wheat|wholegrain|whole wheat,whole grain,wholewheat,wholegrain,wholemeal,bulgur|vollkorn,vollkornbrot,vollkornnudeln,bulgur|pan integral,pasta integral,trigo integral,bulgur|цельнозерновой хлеб,булгур|მთლიანი მარცვალი,ბულგური
    bean|legume|bean,black bean,kidney bean,white bean,gigantes|bohne,bohnen,kidneybohnen|alubia,alubias,frijol,frijoles,judías|фасоль|ლობიო
    broadbean|legume|broad bean,fava,fava bean|ackerbohnen|haba,habas|кормовые бобы|ცერცვი
    chickpea|legume|chickpea,hummus,falafel,garbanzo|kichererbse,kichererbsen,hummus,falafel|garbanzo,garbanzos,hummus,falafel|нут,хумус|მუხუდო,ჰუმუსი
    lentil|legume|lentil|linse,linsen|lenteja,lentejas|чечевица|ოსპი
    pea|legume|pea,green pea,split pea|erbse,erbsen|guisante,guisantes|горох,горошек|ბარდა
    soy|legume|tofu,tempeh,edamame,soybean,soy bean|tofu,tempeh,edamame,sojabohnen|tofu,tempeh,edamame,soja|тофу,соя,эдамаме|ტოფუ,სოიო
    almond|nut|almond|mandel,mandeln|almendra,almendras|миндаль|ნუში
    brazilnut|nut|brazil nut|paranuss,paranüsse|nuez de brasil|бразильский орех|ბრაზილიური კაკალი
    cashew|nut|cashew|cashew,cashews,cashewkerne|anacardo,anacardos|кешью|ქეშიუ
    chestnut|nut|chestnut|marone,maronen,esskastanien|castaña,castañas|каштаны|წაბლი
    hazelnut|nut|hazelnut|haselnuss,haselnüsse|avellana,avellanas|фундук|თხილი
    macadamia|nut|macadamia|macadamia|macadamia|макадамия|მაკადამია
    peanut|nut|peanut|erdnuss,erdnüsse|cacahuete,cacahuetes|арахис|არაქისი
    pecan|nut|pecan|pekannuss,pekannüsse|nuez pecana|пекан|პეკანი
    pinenut|nut|pine nut|pinienkerne|piñón,piñones|кедровые орехи|ფიჭვის კაკალი
    pistachio|nut|pistachio|pistazie,pistazien|pistacho,pistachos|фисташки|ფისტა
    walnut|nut|walnut|walnuss,walnüsse|nuez,nueces|грецкие орехи,грецкий орех|ნიგოზი
    chia|seed|chia,chia seed|chia,chiasamen|chía|чиа|ჩია
    flax|seed|flaxseed,flax seed,linseed|leinsamen|linaza|семена льна|სელის თესლი
    hemp|seed|hemp seed,hemp heart|hanfsamen|semillas de cáñamo|семена конопли|კანაფის თესლი
    poppy|seed|poppy seed|mohn|semillas de amapola|мак|ყაყაჩოს თესლი
    pumpkinseed|seed|pumpkin seed|kürbiskerne|pipas de calabaza,semillas de calabaza|тыквенные семечки|გოგრის თესლი
    sesame|seed|sesame,sesame seed,tahini|sesam,tahini|sésamo,tahini|кунжут,тахини|სეზამი
    sunflowerseed|seed|sunflower seed|sonnenblumenkerne|pipas,pipas de girasol|семечки подсолнуха|მზესუმზირა
    basil|herb|basil,pesto|basilikum,pesto|albahaca|базилик|რეჰანი
    bay|herb|bay leaf,bay leaves|lorbeer|laurel|лавровый лист|დაფნა
    blackpepper|herb|black pepper,pepper black,white pepper|pfeffer|pimienta|чёрный перец|შავი პილპილი
    cardamom|herb|cardamom|kardamom|cardamomo|кардамон|ილი
    chili|herb|chili,chilli,jalapeno,cayenne|chili|chile,guindilla|чили|ჩილი
    chive|herb|chive|schnittlauch|cebollino|шнитт лук|შნიტხახვი
    cinnamon|herb|cinnamon|zimt|canela|корица|დარიჩინი
    clove|herb|cloves|nelken|clavo de olor|гвоздика|მიხაკი
    coriander|herb|coriander,cilantro|koriander|cilantro|кориандр,кинза|ქინძი
    cumin|herb|cumin|kreuzkümmel|comino|зира,кумин|ძირა
    dill|herb|dill|dill|eneldo|укроп|კამა
    ginger|herb|ginger|ingwer|jengibre|имбирь|ჯანჯაფილი
    mint|herb|mint|minze|menta,hierbabuena|мята|პიტნა
    nutmeg|herb|nutmeg|muskatnuss|nuez moscada|мускатный орех|ჯავზი
    oregano|herb|oregano|oregano|orégano|орегано|ორეგანო
    paprika|herb|paprika|paprikapulver|pimentón|паприка|პაპრიკა
    parsley|herb|parsley|petersilie|perejil|петрушка|ოხრახუში
    rosemary|herb|rosemary|rosmarin|romero|розмарин|როზმარინი
    saffron|herb|saffron|safran|azafrán|шафран|ზაფრანა
    sage|herb|sage|salbei|salvia|шалфей|სალბი
    tarragon|herb|tarragon|estragon|estragón|эстрагон,тархун|ტარხუნა
    thyme|herb|thyme|thymian|tomillo|тимьян,чабрец|ქონდარი
    turmeric|herb|turmeric|kurkuma|cúrcuma|куркума|კურკუმა
    """
}

public enum PlantVariety {
    /// Lower-case words without accents.
    static func tokens(_ name: String) -> [String] {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        return String(plain.map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").map(String.init)
    }

    /// A word right after a plant that turns it into something else: "apple juice", "potato chips".
    private static let after: Set<String> = [
        "juice", "nectar", "drink", "milk", "oil", "syrup", "starch", "jam", "jelly", "marmalade", "vinegar", "cider", "wine",
        "beer", "ale", "liqueur", "tea", "latte", "ketchup", "sugar", "chips", "crisps", "fries", "flakes", "tortilla", "dog",
        "candy", "chocolate", "spice", "extract", "essence", "gum", "soda", "ice", "iced", "sorbet", "yogurt", "yoghurt",
        "cake", "cakes", "pie", "pies", "tart", "tarts", "crumble", "muffin", "muffins", "cookie", "cookies", "biscuit",
        "biscuits", "pastry", "strudel", "croissant", "bar", "bars", "cracker", "crackers", "water",
        "saft", "eis", "kuchen", "chocolade", "schokolade"]
    /// The same said before the plant: "oil, olive", "zumo de naranja", "сок яблоко".
    private static let before: Set<String> = [
        "juice", "oil", "syrup", "jam", "chips", "crisps",
        "zumo", "jugo", "aceite", "leche", "mermelada", "sirope", "vinagre", "vino", "tarta", "pastel", "helado", "yogur",
        "bebida", "te", "infusion", "сок", "масло", "варенье", "джем", "сироп", "чаи"]
    /// Those of the two that are about one plant only: "tomato and olive oil" still has its tomato. The rest speak for
    /// every plant named with them: "orange and mango juice", "zumo de naranja y mango".
    private static let single: Set<String> = [
        "milk", "oil", "starch", "vinegar", "sugar", "chips", "crisps", "fries", "flakes", "tortilla", "dog", "gum", "spice",
        "aceite", "leche", "vinagre", "масло"]
    private static let joins: Set<String> = ["and", "und", "y", "e", "и", "და"]
    /// A word anywhere in the name that makes the plants in it a flavour or a sweet.
    private static let anywhere: Set<String> = [
        "flavour", "flavor", "flavoured", "flavored", "flavouring", "flavoring", "candy", "candies", "gummy", "gummies",
        "cola", "lemonade", "liqueur", "soda", "cake", "cookie", "cookies", "geschmack", "sabor", "вкусом"]
    /// Beans that are not beans.
    private static let notBeans: Set<String> = ["jelly", "coffee", "vanilla", "cocoa", "cacao"]
    private static let links: Set<String> = ["de", "of", "from"]

    private struct Entry { let words: [String]; let plant: String }
    /// The phrases by their first word, longest first. Built once for each language used.
    private static let index: [String: [String: [Entry]]] = {
        var out: [String: [String: [Entry]]] = [:]
        for language in Plant.languages {
            var byFirst: [String: [Entry]] = [:]
            for plant in Plant.all {
                for phrase in plant.words[language] ?? [] {
                    let words = tokens(phrase)
                    guard let first = words.first, let last = words.last else { continue }
                    var ends = [last]
                    if language == "en" {
                        ends += [last + "s", last + "es"]
                        if last.hasSuffix("y") { ends.append(last.dropLast() + "ies") }
                    }
                    for end in ends {
                        let form = words.dropLast() + [end]
                        byFirst[form.count == 1 ? end : first, default: []].append(Entry(words: Array(form), plant: plant.id))
                    }
                }
            }
            out[language] = byFirst.mapValues { $0.sorted { $0.words.count > $1.words.count } }
        }
        return out
    }()

    /// The plants `name` says, and which of its words said them.
    static func read(_ name: String, language: String) -> (plants: [String], used: Set<Int>, words: [String]) {
        let words = tokens(name)
        guard anywhere.isDisjoint(with: words) else { return ([], [], words) }
        let tables = [index[language], language == "en" ? nil : index["en"]].compactMap { $0 }
        // Words that start a new item of a list: a run of plants does not reach across a comma.
        var starts = Set<Int>(), at = 0
        for item in name.split(whereSeparator: { ",;()+/".contains($0) }) { starts.insert(at); at += tokens(String(item)).count }
        var hits: [(range: Range<Int>, plant: String, kept: Bool)] = [], i = 0
        while i < words.count {
            // The app's language first: "Paprika" is a vegetable in German and a spice in English.
            let hit = tables.lazy.compactMap { table in
                table[words[i]]?.first { e in i + e.words.count <= words.count && Array(words[i..<(i + e.words.count)]) == e.words }
            }.first
            guard let hit else { i += 1; continue }
            let next = i + hit.words.count
            let follows = next < words.count ? words[next] : ""
            let leads = i > 1 && links.contains(words[i - 1]) ? words[i - 2] : i > 0 ? words[i - 1] : ""
            var kept = !after.contains(follows) && !before.contains(leads)
            // Bread counts for a whole grain only: "rye bread", not "banana bread".
            if follows == "bread", Plant.byId[hit.plant]?.kind != .wholegrain { kept = false }
            if hit.plant == "bean", i > 0, notBeans.contains(words[i - 1]) { kept = false }
            // The plants just before this one, when nothing but "and" lies between.
            var first = hits.count
            while first > 0 {
                let from = first == hits.count ? i : hits[first].range.lowerBound, to = hits[first - 1].range.upperBound
                guard words[to..<from].allSatisfy(joins.contains), (to...from).allSatisfy({ !starts.contains($0) }) else { break }
                first -= 1
            }
            hits.append((i..<next, hit.plant, kept))
            if after.contains(follows), !single.contains(follows) {
                for h in first..<hits.count { hits[h].kept = false }
            } else if first < hits.count - 1 {
                let head = hits[first].range.lowerBound
                let lead = head > 1 && links.contains(words[head - 1]) ? words[head - 2] : head > 0 ? words[head - 1] : ""
                if before.contains(lead), !single.contains(lead) { hits[hits.count - 1].kept = false }
            }
            i = next
        }
        var plants: [String] = [], used = Set<Int>()
        for hit in hits where hit.kept {
            used.formUnion(hit.range)
            if !plants.contains(hit.plant) { plants.append(hit.plant) }
        }
        return (plants, used, words)
    }

    /// The ids of the plants `name` says, in the order it says them.
    public static func plants(in name: String, language: String = "en") -> [String] { read(name, language: language).plants }
}
