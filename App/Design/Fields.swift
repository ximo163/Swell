import SwellCore
import SwiftUI

/// 表单里的一行：左边名字，右边内容。
struct FormRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 14) {
            Text(label).font(Typeface.body(12.5, .medium)).foregroundStyle(Palette.inkSoft).frame(width: 78, alignment: .trailing)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
