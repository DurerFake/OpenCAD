import SwiftUI

struct HatchPalette: View {
    @Binding var spec: HatchSpec
    let layerRGB: UInt32
    @Environment(\.dismiss) private var dismiss

    private func swatch(_ index: Int) -> some View {
        let rgb = index == 256 ? layerRGB : oc_aci_rgb(UInt32(index))
        let color = Color(.sRGB,red:Double(rgb >> 16 & 255)/255,
                          green:Double(rgb >> 8 & 255)/255,blue:Double(rgb & 255)/255)
        let name = index == 256 ? "随图层" : "\(index)"
        return Button {
            spec.selectColor(index,layerRGB:layerRGB)
            dismiss()
        } label: {
            VStack(spacing:4) {
                RoundedRectangle(cornerRadius:6).fill(color).frame(height:32)
                    .overlay(RoundedRectangle(cornerRadius:6).stroke(.secondary.opacity(0.5)))
                HStack(spacing:2) {
                    Text(name)
                    if spec.colorIndex == index { Image(systemName:"checkmark") }
                }.font(.caption.monospacedDigit())
            }.padding(4)
        }
        .accessibilityLabel(index == 256 ? name : "ACI \(index)")
        .accessibilityAddTraits(spec.colorIndex == index ? .isSelected : [])
    }

    var body: some View {
        ScrollView {
            swatch(256)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:52))],spacing:8) {
                ForEach(1..<256,id:\.self) { index in swatch(index) }
            }
        }
        .padding(.horizontal)
        .navigationTitle("DWG 索引色")
        .navigationBarTitleDisplayMode(.inline)
    }
}
