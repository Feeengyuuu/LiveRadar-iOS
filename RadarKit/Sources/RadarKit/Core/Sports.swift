import Foundation

/// The public scoreboards of ESPN.
public enum Sports {
    public struct League: Sendable, Identifiable { public let id, name: String }
    /// In the order they are offered.
    public static let leagues: [League] = [
        League(id: "basketball/nba", name: "NBA"), League(id: "soccer/eng.1", name: "英超"), League(id: "soccer/uefa.champions", name: "欧冠"), League(id: "soccer/esp.1", name: "西甲"),
        League(id: "soccer/ita.1", name: "意甲"), League(id: "soccer/ger.1", name: "德甲"), League(id: "soccer/fra.1", name: "法甲"), League(id: "soccer/chn.1", name: "中超"),
        League(id: "football/nfl", name: "NFL"), League(id: "hockey/nhl", name: "NHL"), League(id: "baseball/mlb", name: "MLB"), League(id: "mma/ufc", name: "UFC")]

    /// A league that does not answer is left out. Fails only when none does.
    public static func list(from: Date, to: Date) async throws -> [Match] {
        try await withThrowingTaskGroup(of: [Match]?.self) { group in
            for league in leagues { group.addTask { try? await list(league, from: from, to: to) } }
            var all: [Match] = [], answered = false
            for try await part in group { if let part { answered = true; all += part } }
            guard answered else { throw LiveError.unreadable("scoreboard") }
            return all.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        }
    }

    /// The board shows one day or round. It takes no stretch of days, but tells on which days there is something.
    private static func list(_ league: League, from: Date, to: Date) async throws -> [Match] {
        let first = try await board(league, day: nil)
        let days = days(first, from: from, to: to)
        return await withTaskGroup(of: [Match].self) { group in
            for day in days { group.addTask { await (try? board(league, day: day)).map { read($0, league) } ?? [] } }
            var seen = Set<String>(), all = read(first, league)
            for await part in group { all += part }
            return all.filter { $0.start >= from && $0.start <= to && seen.insert($0.id).inserted }
        }
    }

    private static func board(_ league: League, day: String?) async throws -> JSON {
        let answer = try await HTTP.json("https://site.api.espn.com/apis/site/v2/sports/\(league.id)/scoreboard", query: day.map { [("dates", $0)] } ?? [])
        guard answer["events"].exists else { throw LiveError.unreadable("scoreboard") }
        return answer
    }

    /// The last two days with matches and the next six, as the board wants them.
    static func days(_ answer: JSON, from: Date, to: Date, now: Date = .now) -> [String] {
        let calendar = answer["leagues"][0]["calendar"].list.map(\.string).compactMap(date)
        return (calendar.filter { $0 >= from && $0 <= now }.suffix(2) + calendar.filter { $0 > now && $0 <= to }.prefix(6)).map { day in
            // They are midnight on the American west coast, given in world time.
            day.formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)", timeZone: TimeZone(identifier: "UTC")!, calendar: Calendar(identifier: .gregorian)))
        }
    }

    /// "2026-12-24T00:00Z", which has no seconds.
    static func date(_ text: String) -> Date? { try? Date(text.replacingOccurrences(of: #"T(\d\d:\d\d)Z$"#, with: "T$1:00Z", options: .regularExpression), strategy: .iso8601) }

    static func read(_ answer: JSON, _ league: League) -> [Match] {
        answer["events"].list.compactMap { item in
            let id = item["id"].string, one = item["competitions"][0], type = item["status"]["type"], what = type["name"].string
            guard !id.isEmpty, let start = date(item["date"].string) else { return nil }
            func side(_ which: String) -> Match.Side? {
                guard let found = one["competitors"].list.first(where: { $0["homeAway"].string == which && $0["team"].exists }) else { return nil }
                let team = found["team"], name = team["displayName"].string
                guard !name.isEmpty else { return nil }
                return Match.Side(name: names[name] ?? name, logo: team["logo"].url, score: found["score"].int ?? 0, original: "\(name) \(team["abbreviation"].string)")
            }
            let off = ["POSTPONED": "延期", "CANCELED": "取消", "SUSPENDED": "中断", "ABANDONED": "中止"].first { what.contains($0.key) }?.value
            let state: Match.State = switch type["state"].string { case "in": .live; case "post": .over; default: .soon }
            var channels: [String] = []
            for name in one["broadcasts"].list.sorted(by: { $0["market"].string == "national" && $1["market"].string != "national" }).flatMap({ $0["names"].list.map(\.string) }) where !channels.contains(name) { channels.append(name) }
            let home = side("home"), away = side("away"), both = home != nil && away != nil
            return Match(id: "e\(id)", kind: .sport, event: league.name, stage: off ?? (state == .live ? type["shortDetail"].string : one["notes"][0]["headline"].string),
                         start: start, timed: (one["timeValid"].raw as? NSNumber)?.boolValue ?? true, state: state, home: both ? home : nil, away: both ? away : nil,
                         title: item["name"].string, page: item["links"].list.lazy.compactMap { $0["href"].url }.first { $0.host()?.hasSuffix("espn.com") == true }, channels: channels)
        }
    }

    /// The names used in Chinese. Teams that are not here keep their own.
    static let names: [String: String] = {
        let all = """
        Atlanta Hawks=老鹰|Boston Celtics=凯尔特人|Brooklyn Nets=篮网|Charlotte Hornets=黄蜂|Chicago Bulls=公牛|Cleveland Cavaliers=骑士|Dallas Mavericks=独行侠|Denver Nuggets=掘金|Detroit Pistons=活塞|Golden State Warriors=勇士|Houston Rockets=火箭|Indiana Pacers=步行者|LA Clippers=快船|Los Angeles Clippers=快船|Los Angeles Lakers=湖人|Memphis Grizzlies=灰熊|Miami Heat=热火|Milwaukee Bucks=雄鹿|Minnesota Timberwolves=森林狼|New Orleans Pelicans=鹈鹕|New York Knicks=尼克斯|Oklahoma City Thunder=雷霆|Orlando Magic=魔术|Philadelphia 76ers=76人|Phoenix Suns=太阳|Portland Trail Blazers=开拓者|Sacramento Kings=国王|San Antonio Spurs=马刺|Toronto Raptors=猛龙|Utah Jazz=爵士|Washington Wizards=奇才
        Arsenal=阿森纳|Aston Villa=阿斯顿维拉|AFC Bournemouth=伯恩茅斯|Brentford=布伦特福德|Brighton & Hove Albion=布莱顿|Burnley=伯恩利|Chelsea=切尔西|Coventry City=考文垂|Crystal Palace=水晶宫|Everton=埃弗顿|Fulham=富勒姆|Hull City=赫尔城|Ipswich Town=伊普斯维奇|Leeds United=利兹联|Leicester City=莱斯特城|Liverpool=利物浦|Manchester City=曼城|Manchester United=曼联|Newcastle United=纽卡斯尔联|Nottingham Forest=诺丁汉森林|Southampton=南安普顿|Sunderland=桑德兰|Tottenham Hotspur=热刺|West Ham United=西汉姆联|Wolverhampton Wanderers=狼队
        Real Madrid=皇家马德里|Barcelona=巴塞罗那|Atlético Madrid=马德里竞技|Athletic Club=毕尔巴鄂竞技|Real Sociedad=皇家社会|Real Betis=皇家贝蒂斯|Sevilla=塞维利亚|Valencia=瓦伦西亚|Villarreal=比利亚雷亚尔|Girona=赫罗纳|Osasuna=奥萨苏纳|Celta Vigo=塞尔塔|Getafe=赫塔费|Rayo Vallecano=巴列卡诺|Mallorca=马洛卡|Alavés=阿拉维斯|Espanyol=西班牙人|Levante=莱万特|Elche=埃尔切|Real Oviedo=皇家奥维耶多
        Internazionale=国际米兰|AC Milan=AC米兰|Juventus=尤文图斯|Napoli=那不勒斯|AS Roma=罗马|Lazio=拉齐奥|Atalanta=亚特兰大|Fiorentina=佛罗伦萨|Bologna=博洛尼亚|Torino=都灵|Udinese=乌迪内斯|Genoa=热那亚|Cagliari=卡利亚里|Lecce=莱切|Parma=帕尔马|Como=科莫|Sassuolo=萨索洛|Hellas Verona=维罗纳|Venezia=威尼斯|Monza=蒙扎|Cremonese=克雷莫纳|Pisa=比萨
        Bayern Munich=拜仁慕尼黑|Borussia Dortmund=多特蒙德|Bayer Leverkusen=勒沃库森|RB Leipzig=莱比锡|Eintracht Frankfurt=法兰克福|VfB Stuttgart=斯图加特|SC Freiburg=弗赖堡|VfL Wolfsburg=沃尔夫斯堡|Borussia Mönchengladbach=门兴|1. FC Union Berlin=柏林联合|Werder Bremen=不来梅|TSG Hoffenheim=霍芬海姆|Mainz=美因茨|FC Augsburg=奥格斯堡|FC Cologne=科隆|Hamburg SV=汉堡|Schalke 04=沙尔克04|St. Pauli=圣保利
        Paris Saint-Germain=巴黎圣日耳曼|Marseille=马赛|AS Monaco=摩纳哥|Lyon=里昂|Lille=里尔|Nice=尼斯|Lens=朗斯|Stade Rennais=雷恩|Strasbourg=斯特拉斯堡|Brest=布雷斯特|Toulouse=图卢兹|Nantes=南特|Lorient=洛里昂|AJ Auxerre=欧塞尔|Angers=昂热|Le Havre AC=勒阿弗尔|Paris FC=巴黎FC|Troyes=特鲁瓦
        Benfica=本菲卡|FC Porto=波尔图|Sporting CP=葡萄牙体育|Ajax Amsterdam=阿贾克斯|PSV Eindhoven=埃因霍温|Feyenoord Rotterdam=费耶诺德|Club Brugge=布鲁日|Galatasaray=加拉塔萨雷|Fenerbahce=费内巴切|Celtic=凯尔特人(苏格兰)|Olympiacos=奥林匹亚科斯
        Shanghai Port=上海海港|Shanghai Shenhua=上海申花|Beijing Guoan=北京国安|Shandong Taishan=山东泰山|Chengdu Rongcheng=成都蓉城|Zhejiang Professional=浙江队|Tianjin Jinmen Tiger=天津津门虎|Henan=河南队|Wuhan Three Towns=武汉三镇|Qingdao Hainiu=青岛海牛|Qingdao West Coast=青岛西海岸|Yunnan Yukun=云南玉昆|Dalian Yingbo=大连英博|Shenzhen Peng City=深圳新鹏城|Meizhou Hakka=梅州客家|Changchun Yatai=长春亚泰
        Arizona Cardinals=红雀|Atlanta Falcons=猎鹰|Baltimore Ravens=乌鸦|Buffalo Bills=比尔|Carolina Panthers=黑豹|Chicago Bears=熊|Cincinnati Bengals=猛虎|Cleveland Browns=布朗|Dallas Cowboys=牛仔|Denver Broncos=野马|Detroit Lions=雄狮|Green Bay Packers=包装工|Houston Texans=德州人|Indianapolis Colts=小马|Jacksonville Jaguars=美洲虎|Kansas City Chiefs=酋长|Las Vegas Raiders=突袭者|Los Angeles Chargers=闪电|Los Angeles Rams=公羊|Miami Dolphins=海豚|Minnesota Vikings=维京人|New England Patriots=爱国者|New Orleans Saints=圣徒|New York Giants=巨人|New York Jets=喷气机|Philadelphia Eagles=老鹰(费城)|Pittsburgh Steelers=钢人|San Francisco 49ers=49人|Seattle Seahawks=海鹰|Tampa Bay Buccaneers=海盗|Tennessee Titans=泰坦|Washington Commanders=指挥官
        Deportivo=拉科鲁尼亚|Racing Santander=桑坦德竞技|Frosinone=弗罗西诺内|Le Mans=勒芒
        Anaheim Ducks=小鸭|Boston Bruins=棕熊|Buffalo Sabres=军刀|Calgary Flames=火焰|Carolina Hurricanes=飓风|Chicago Blackhawks=黑鹰|Colorado Avalanche=雪崩|Columbus Blue Jackets=蓝衣|Dallas Stars=星|Detroit Red Wings=红翼|Edmonton Oilers=油人|Florida Panthers=美洲豹|Los Angeles Kings=国王(洛杉矶)|Minnesota Wild=荒野|Montreal Canadiens=加拿大人|Nashville Predators=掠夺者|New Jersey Devils=魔鬼|New York Islanders=岛人|New York Rangers=游骑兵(纽约)|Ottawa Senators=参议员|Philadelphia Flyers=飞人|Pittsburgh Penguins=企鹅|San Jose Sharks=鲨鱼|Seattle Kraken=海怪|St. Louis Blues=蓝调|Tampa Bay Lightning=闪电(坦帕湾)|Toronto Maple Leafs=枫叶|Utah Mammoth=猛犸|Vancouver Canucks=加人|Vegas Golden Knights=金骑士|Washington Capitals=首都人|Winnipeg Jets=喷气机(温尼伯)
        Arizona Diamondbacks=响尾蛇|Atlanta Braves=勇士(亚特兰大)|Baltimore Orioles=金莺|Boston Red Sox=红袜|Chicago Cubs=小熊|Chicago White Sox=白袜|Cincinnati Reds=红人|Cleveland Guardians=守护者|Colorado Rockies=落基山|Detroit Tigers=老虎|Houston Astros=太空人|Kansas City Royals=皇家|Los Angeles Angels=天使|Los Angeles Dodgers=道奇|Miami Marlins=马林鱼|Milwaukee Brewers=酿酒人|Minnesota Twins=双城|New York Mets=大都会|New York Yankees=洋基|Athletics=运动家|Philadelphia Phillies=费城人|Pittsburgh Pirates=海盗(匹兹堡)|San Diego Padres=教士|San Francisco Giants=巨人(旧金山)|Seattle Mariners=水手|St. Louis Cardinals=红雀(圣路易斯)|Tampa Bay Rays=光芒|Texas Rangers=游骑兵(得克萨斯)|Toronto Blue Jays=蓝鸟|Washington Nationals=国民
        """
        var found: [String: String] = [:]
        for pair in all.split(whereSeparator: { $0 == "|" || $0.isNewline }) {
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { found[parts[0]] = parts[1] }
        }
        return found
    }()
}
