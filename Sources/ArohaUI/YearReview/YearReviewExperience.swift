import ArohaCore
import ArohaDesign
import SwiftUI

struct YearReviewExperience: View {
  let review: YearReview
  let onClose: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var sample = false
  @State private var page: Int
  private let gold = Color(rgb: 0xFFE2A8)

  init(review: YearReview, startsWithInvitation: Bool, onClose: @escaping () -> Void) {
    self.review = review
    self.onClose = onClose
    _page = State(initialValue: startsWithInvitation || review.seconds == 0 ? 0 : 1)
  }

  private var data: YearReview { sample ? .sample(year: review.year) : review }
  private var sparse: Bool { data.days < 2 && data.works < 2 }
  private var last: Int { sparse ? 1 : 4 }
  private var year: String { String(review.year) }

  var body: some View {
    ZStack {
      WinterSky(chapter: page)
      VStack(alignment: .leading, spacing: 0) {
        header
        Spacer()
        Group {
          switch page {
          case 0: invitation
          case 1 where sparse: shortStory
          case 1: overview
          case 2: lateShow
          case 3: favorites
          default: finale
          }
        }.frame(width: 490, alignment: .leading)
          .id(page + (sample ? 10 : 0))
          .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 8)))
        Spacer()
        footer
      }
      .padding(.horizontal, 52).padding(.vertical, 36)
    }
    .frame(width: 840, height: 552).clipped()
    .foregroundStyle(.white)
    .buttonStyle(.plain)
    .onKeyPress(.rightArrow) {
      if page < last { advance() }
      return .handled
    }
    .onKeyPress(.leftArrow) {
      back()
      return .handled
    }
    .onExitCommand(perform: onClose)
  }

  private var header: some View {
    HStack(spacing: 10) {
      Image(systemName: "play.rectangle.fill").foregroundStyle(gold).font(.system(size: 17))
      Text("Aroha").font(.system(size: 17, weight: .bold, design: .rounded))
      Text("／").opacity(0.45)
      Text(page == 0 ? "年末特别放映" : year + "  年度回顾")
        .font(.system(size: 13, weight: .medium)).tracking(1.2).opacity(0.85)
      if sample {
        Text("示例数据").font(.system(size: 12, weight: .medium)).foregroundStyle(gold)
          .padding(.horizontal, 9).padding(.vertical, 4)
          .background(gold.opacity(0.14), in: Capsule())
      }
      Spacer()
      if page > 0 {
        Button(sample ? "看我的记录" : "看完整示例") { switchMode(!sample) }
          .font(.system(size: 13, weight: .medium)).padding(.trailing, 13)
      }
      Button(action: onClose) {
        Image(systemName: "xmark").font(.system(size: 13, weight: .medium))
          .frame(width: 32, height: 32).background(.white.opacity(0.12), in: Circle())
      }.keyboardShortcut(.cancelAction).accessibilityLabel("关闭年度回顾")
    }
  }

  private var invitation: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(year).font(.system(size: 100, weight: .medium, design: .serif)).italic()
        .tracking(-3).foregroundStyle(gold)
      headline("你的年度观影回顾")
      caption(review.seconds > 0 ? "还记得在这里按下播放的第一天吗？" : "等你看过第一部作品，这里就会有你的故事。")
        .padding(.top, 8)
    }.padding(.bottom, 22)
  }

  private var shortStory: some View {
    VStack(alignment: .leading, spacing: 18) {
      eyebrow("第一场放映  ·  " + firstDay)
      headline("从这一幕开始")
      if let favorite = data.favorites.first {
        Text(favorite.title).font(.system(size: 23, weight: .semibold))
          .lineLimit(2).fixedSize(horizontal: false, vertical: true).foregroundStyle(gold)
      }
      caption("你在这部作品上停留了 " + time(data.seconds) + "。\n下次按下播放，我们再接着写。")
    }
  }

  private var overview: some View {
    VStack(alignment: .leading, spacing: 13) {
      eyebrow("01   /   一年的放映日历")
      headline(time(data.seconds))
      caption(
        "从 " + firstDay + " 起，你有 " + String(data.days) + " 天在这里看过影片，共 " + String(data.works) + " 部。")
      ReviewChart(values: data.months, hourly: false).frame(width: 480, height: 132).padding(
        .top, 14)
    }
  }

  private var lateShow: some View {
    let hour = data.peakHour ?? 0
    return VStack(alignment: .leading, spacing: 13) {
      eyebrow("02   /   你的放映时间")
      headline(String(format: "%02d:00 – %02d:00", hour, hour + 1))
      caption(
        (hour >= 21 || hour < 5 ? "夜深了，屏幕还亮着。" : "一天里，你在这时看得最久。") + "这个时段累计看了 "
          + time(data.hours[hour]) + "。")
      ReviewChart(values: data.hours, hourly: true).frame(width: 480, height: 132).padding(.top, 14)
    }
  }

  private var favorites: some View {
    VStack(alignment: .leading, spacing: 18) {
      eyebrow("03   /   " + (data.genre.map { "看得最多的类型 · " + $0 } ?? "按观看时长排序"))
      headline("陪你最久的故事")
      ForEach(Array(data.favorites.prefix(3).enumerated()), id: \.offset) { index, item in
        HStack(spacing: 14) {
          Text(String(format: "%02d", index + 1)).font(.system(size: 25, design: .serif)).italic()
            .foregroundStyle(gold)
          VStack(alignment: .leading, spacing: 5) {
            Text(item.title).font(.system(size: 17, weight: .medium)).lineLimit(1).help(item.title)
            if item.episodes > 0 {
              Text("看过 " + String(item.episodes) + " 集").font(.system(size: 12)).opacity(0.68)
            }
          }
          Spacer()
          Text(time(item.seconds)).font(.system(size: 14, weight: .medium)).foregroundStyle(gold).fixedSize()
        }.frame(width: 428, alignment: .leading)
      }
    }
  }

  private var finale: some View {
    VStack(alignment: .leading, spacing: 16) {
      eyebrow("04   /   片尾")
      headline("明年，继续看吧。")
      if let title = data.longestTitle {
        caption("最长的一次放映，你和《" + title + "》\n一起度过了 " + time(data.longestSeconds) + "。").lineLimit(4)
      }
      if data.completed > 0 { caption("这一年，有 " + String(data.completed) + " 场放映陪你走到片尾。") }
    }
  }
  private var footer: some View {
    HStack(spacing: 20) {
      if page == 0 {
        primary(review.seconds > 0 ? "打开我的回顾" : "预览完整示例", icon: "play.fill", action: advance)
        if review.seconds > 0 {
          Button("看完整示例") { switchMode(true) }.font(.system(size: 14, weight: .medium))
        }
        Spacer()
        Button("稍后再看", action: onClose).font(.system(size: 13)).opacity(0.88)
      } else {
        Button(action: back) {
          Image(systemName: "chevron.backward").frame(width: 40, height: 40)
            .background(.white.opacity(0.12), in: Circle())
        }.keyboardShortcut(.leftArrow, modifiers: []).accessibilityLabel("上一页")
        if last > 1 {
          HStack(spacing: 5) {
            ForEach(1...last, id: \.self) { i in
              Capsule().fill(i == page ? gold : .white.opacity(0.26)).frame(
                width: i == page ? 28 : 7, height: 5)
            }
          }
        }
        Spacer()
        primary(page == last ? "看完了" : "下一页", icon: page == last ? "checkmark" : "arrow.right") {
          if page == last { onClose() } else { advance() }
        }
      }
    }.frame(height: 44)
  }

  private func primary(_ text: String, icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 9) {
        Image(systemName: icon).font(.system(size: 12, weight: .bold))
        Text(text).font(.system(size: 15, weight: .semibold))
      }.foregroundStyle(Color(rgb: 0x19203D)).padding(.horizontal, 23)
        .frame(height: 43).background(gold, in: Capsule()).contentShape(Capsule())
    }.keyboardShortcut(.defaultAction)
  }

  private func headline(_ s: String) -> some View {
    Text(s).font(.system(size: 41, weight: .semibold, design: .serif)).lineLimit(1)
      .minimumScaleFactor(0.65)
  }
  private func eyebrow(_ s: String) -> some View {
    Text(s).font(.system(size: 14, weight: .semibold)).tracking(1.8).foregroundStyle(gold)
  }
  private func caption(_ s: String) -> some View {
    Text(s).font(.system(size: 16)).lineSpacing(7).foregroundStyle(.white.opacity(0.85))
      .frame(maxWidth: 438, alignment: .leading)
  }
  private var firstDay: String {
    guard let day = data.firstDay else { return "今年" }
    return String(day / 100 % 100) + " 月 " + String(day % 100) + " 日"
  }
  private func time(_ amount: Double) -> String {
    let seconds = max(1, Int(amount.rounded()))
    if seconds < 60 { return String(seconds) + " 秒" }
    let h = seconds / 3600
    let m = seconds / 60 % 60
    if h < 1 { return String(m) + " 分钟" }
    return String(h) + " 小时" + (m == 0 ? "" : " " + String(m) + " 分钟")
  }

  private var motion: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.35) }
  private func advance() {
    withAnimation(motion) {
      if page == 0 && review.seconds == 0 { sample = true }
      page = min(last, page + 1)
    }
  }
  private func back() {
    withAnimation(motion) {
      if page <= 1 {
        sample = false
        page = 0
      } else {
        page -= 1
      }
    }
  }
  private func switchMode(_ useExample: Bool) {
    withAnimation(motion) {
      sample = useExample
      page = useExample || review.seconds > 0 ? 1 : 0
    }
  }
}
