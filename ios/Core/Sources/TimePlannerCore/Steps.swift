import Foundation

/// One small step inside a life / chores block. Work blocks and meetings have none: they are done as a whole.
public struct Step: Equatable, Sendable {
    public enum Kind: String, Sendable { case list, first, wash, till, play }

    /// Title, minutes (nil = no timer), hint, the "做不动" minimal version, special kind, button text.
    public var t: String
    public var m: Int?
    public var h: String
    public var s: String?
    public var k: Kind?
    public var b: String?

    public init(_ t: String, m: Int? = nil, h: String, s: String? = nil, k: Kind? = nil, b: String? = nil) {
        self.t = t
        self.m = m
        self.h = h
        self.s = s
        self.k = k
        self.b = b
    }
}

/// What the steps depend on besides the block itself.
public struct StepContext: Equatable, Sendable {
    /// Key of the wake-up block that is running late (then it gets the quick version).
    public var lateKey: String
    /// The shower was put off until after tonight's meeting.
    public var later: Bool
    /// 0 = Sunday … 6 = Saturday.
    public var weekday: Int
    public var oddWeek: Bool

    public init(lateKey: String = "", later: Bool = false, weekday: Int, oddWeek: Bool) {
        self.lateKey = lateKey
        self.later = later
        self.weekday = weekday
        self.oddWeek = oddWeek
    }
}

/// Same steps, wording and order as the web app's stepsOf() — keep the two in step.
public enum Steps {
    static let up = Step("下床", m: 1, h: "站起来就算完成。", s: "先把两只脚放到地上。")
    static let water = Step("喝水，换衣服", m: 3, h: "穿手边那套就行。", s: "先喝一口水。")
    static let wash = Step("洗漱", m: 10, h: "手机留在外面。", s: "只刷牙。")
    static let eat = Step("吃早饭", m: 15, h: "拿最顺手的那样。", s: "拿一根香蕉或一盒酸奶。")
    static let bag = Step("拿包，出门", m: 3, h: "电脑、充电器、钥匙。", s: "先把鞋穿上。")
    static let buy = Step("顺路采购", m: 30, h: "只买亮着的，买到就点掉。", s: "只买早饭那几样。", k: .list)
    static let fridge = Step("东西放进冰箱", m: 5, h: "放完就没事了。", s: "只放冷藏冷冻的。")
    static let shower = Step("现在去洗澡", m: 15, h: "洗完就能玩了。", s: "先把毛巾拿进去。")

    static func has(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    public static func of(_ b: Block?, _ x: StepContext) -> [Step] {
        guard let b, b.c != "work", !b.meet else { return [] }
        let t = b.t
        if has(t, "起床|早饭") {
            if x.lateKey == b.key {
                var quick = wash
                quick.m = 5
                quick.h = "刷牙洗脸就够。"
                return [up, water, quick, Step("拿上早饭", m: 5, h: "边走边吃也算数。", s: "先拿一样。")]
            }
            return [up, water, wash, eat]
                + (has(t, "收拾") ? [Step("收拾 10 分钟", m: 10, h: "碗、台面、垃圾。到点就停，剩下的留给周末。", s: "只把垃圾拎到门口。")] : [])
        }
        if has(t, "溜达|锻炼|运动") {
            return [x.weekday == 3
                ? Step("溜达，顺路补货", m: 30, h: "带上垃圾。奶、水果、面包，买到就点掉。", s: "下楼走 5 分钟就回来。", k: .list)
                : Step("出门溜达", m: 20, h: "带上垃圾。下雨就去蹬椭圆仪。", s: "下楼走 5 分钟就回来。")]
        }
        if has(t, "到家|晚饭|洗澡") {
            return [Step("放包，先别坐", m: 1, h: "坐下就起不来了。", s: "把包放下就行。"),
                    Step("垃圾和碗归位", m: 5, h: "到点就停，剩下的留给早上。", s: "只收一个碗。"),
                    Step("早饭还有吗？", m: 1, h: "缺什么点亮什么，明天顺路买。", s: "打开冰箱看一眼。", k: .list),
                    Step("吃晚饭", m: 30, h: "离开屏幕吃。", s: "先吃几口。"),
                    Step("洗澡", m: 15, h: "今晚还有会，可以点「会后再洗」。", s: "先把毛巾拿进去。", k: .wash),
                    Step("明早第一件事", m: 1, h: "写小一点，5 分钟能开始的那种。它会排到清单最上面。", s: "点一个现成的。", k: .first, b: "写好了")]
        }
        if b.c == "fun" && b.e >= 22 * 60 {
            return (x.later ? [shower] : [])
                + [Step("玩到几点？", h: "选好再开。", k: .till, b: "开玩"),
                   Step("玩", h: "到点了就打完这局。", k: .play, b: "收了"),
                   Step("关机，睡觉", h: "手机放远一点充电。", s: "先躺下，关灯。", b: "晚安")]
        }
        if has(t, "出门") {
            return [Step("看一眼缺什么", m: 3, h: "缺什么点亮什么。", s: "只看冰箱。", k: .list), bag,
                    Step("出去玩", h: "今天不用干活。往回走的时候再点。", b: "准备回家了"), buy, fridge]
        }
        if has(t, "打扫|家务|洗衣") {
            return [Step("衣服扔进洗衣机", m: 5, h: x.oddWeek ? "这周连床单毛巾一起洗。" : "这周只洗衣服。", s: "先把脏衣服堆到一起。"),
                    Step("刷厕所", m: 10, h: "马桶、台盆，别的不管。", s: "只倒洁厕剂。"),
                    x.oddWeek ? Step("清冰箱", m: 15, h: "扔掉过期的，擦一层就行。", s: "只扔一样东西。")
                        : Step("扫地拖地", m: 15, h: "先扫看得见的地方。", s: "只扫床边。")]
        }
        if has(t, "采购|补货") { return [buy, fridge] }
        return []
    }
}
