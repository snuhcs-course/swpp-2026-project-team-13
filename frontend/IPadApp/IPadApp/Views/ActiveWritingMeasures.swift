import SwiftUI

// Presentation only: the exported paper and PencilKit coordinate system stay intact.
struct ActiveWritingMeasures: View {
    let layout: SheetLayout
    let range: ClosedRange<Int>?
    var body: some View {
        GeometryReader { proxy in
            let scale=proxy.size.width/CGFloat(layout.logicalWidth)
            if let range {
                ForEach(layout.systems.indices,id:\.self) { index in
                    let system=layout.systems[index]
                    ForEach(system.firstMeasure...system.lastMeasure,id:\.self) { measure in
                        if range.contains(measure) {
                            let slot=measure-system.firstMeasure
                            let left=CGFloat(system.barlineX[slot])*scale, right=CGFloat(system.barlineX[slot+1])*scale
                            let top=CGFloat(system.staffLineY[0]-58)*scale
                            let height=CGFloat(system.staffLineY[4]-system.staffLineY[0]+116)*scale
                            RoundedRectangle(cornerRadius:7).fill(SolfegeTheme.violet.opacity(0.035))
                                .overlay(RoundedRectangle(cornerRadius:7).stroke(SolfegeTheme.violet.opacity(0.35),lineWidth:1.2))
                                .frame(width:max(0,right-left-4),height:height).position(x:(left+right)/2,y:top+height/2)
                        }
                    }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
