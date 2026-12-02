import SwiftUI

private struct WritingExampleLayoutKey: EnvironmentKey { static let defaultValue: SheetLayout? = nil }
extension EnvironmentValues {
    var writingExampleLayout: SheetLayout? {
        get { self[WritingExampleLayoutKey.self] }
        set { self[WritingExampleLayoutKey.self]=newValue }
    }
}

// This is an overlay illustration. It never adds strokes to the learner's PKDrawing.
struct PencilWritingExample: View {
    let sheetFrame: CGRect
    let layout: SheetLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var began=Date()
    private var scale: CGFloat { sheetFrame.width/CGFloat(layout.logicalWidth) }
    private var staffSpace: CGFloat {
        guard let staff=layout.systems.first, staff.staffLineY.count == 5 else { return 12 }
        return CGFloat(staff.staffLineY[1]-staff.staffLineY[0])
    }
    private var points: [CGPoint] {
        guard let staff=layout.systems.first, staff.barlineX.count >= 3, staff.staffLineY.count == 5 else { return [] }
        // The second bar is clear of the first bar's clef, key and meter.
        let left=staff.barlineX[1], width=staff.barlineX[2]-left
        return (0..<3).map { index in
            CGPoint(x:sheetFrame.minX+CGFloat(left+width*Double(index+1)/4)*scale,
                    y:sheetFrame.minY+(CGFloat(staff.staffLineY[3])-CGFloat(index)*staffSpace/2)*scale)
        }
    }
    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/30,paused:reduceMotion)) { context in
            let progress=reduceMotion ? 3.0 : min(3,context.date.timeIntervalSince(began).truncatingRemainder(dividingBy:6)/1.2)
            let notePoints=points
            ZStack(alignment:.topLeading) {
                Canvas { drawing,_ in
                    for (index,point) in notePoints.enumerated() {
                        let t=min(1,max(0,progress-Double(index)))
                        guard t > 0 else { continue }
                        let head=headPath(at:point)
                        if t >= 0.65 { drawing.fill(head,with:.color(.black)) }
                        else { drawing.stroke(head.trimmedPath(from:0,to:CGFloat(t/0.65)),with:.color(.black),lineWidth:max(1,1.5*scale)) }
                        if t > 0.65 {
                            let down=index == 2
                            let stemX=point.x+(down ? -0.59 : 0.59)*staffSpace*scale
                            var stem=Path(); stem.move(to:CGPoint(x:stemX,y:point.y))
                            stem.addLine(to:CGPoint(x:stemX,y:point.y+(down ? 1 : -1)*3.5*staffSpace*scale*CGFloat((t-0.65)/0.35)))
                            drawing.stroke(stem,with:.color(.black),lineWidth:max(0.8,1.25*scale))
                        }
                    }
                }
                if !reduceMotion, !notePoints.isEmpty, progress < 3 {
                    let index=min(2,Int(progress)), t=progress-Double(index), point=notePoints[index]
                    let tip=penPoint(point,t:t,down:index == 2)
                    PencilExampleArtwork().frame(width:12*scale,height:104*scale)
                        .rotationEffect(.degrees(32),anchor:.bottom)
                        .position(x:tip.x,y:tip.y-52*scale)
                }
            }
        }.accessibilityIdentifier("pencil-writing-example")
    }
    private func headPath(at point:CGPoint) -> Path {
        Path(ellipseIn:CGRect(x:-0.65*staffSpace*scale,y:-0.45*staffSpace*scale,width:1.3*staffSpace*scale,height:0.9*staffSpace*scale))
            .applying(CGAffineTransform(rotationAngle:-0.3))
            .applying(CGAffineTransform(translationX:point.x,y:point.y))
    }
    private func penPoint(_ point:CGPoint,t:Double,down:Bool) -> CGPoint {
        if t < 0.65 {
            let angle=t/0.65*2*Double.pi
            let x=0.65*Double(staffSpace)*cos(angle), y=0.45*Double(staffSpace)*sin(angle)
            return CGPoint(x:point.x+CGFloat(x*cos(-0.3)-y*sin(-0.3))*scale,
                           y:point.y+CGFloat(x*sin(-0.3)+y*cos(-0.3))*scale)
        }
        return CGPoint(x:point.x+(down ? -0.59 : 0.59)*staffSpace*scale,
                       y:point.y+(down ? 1 : -1)*3.5*staffSpace*scale*CGFloat((t-0.65)/0.35))
    }
}

private struct PencilExampleArtwork: View {
    var body: some View {
        GeometryReader { p in
            VStack(spacing:0) {
                RoundedRectangle(cornerRadius:p.size.width/2).fill(.white)
                    .overlay(RoundedRectangle(cornerRadius:p.size.width/2).stroke(Color.gray.opacity(0.5),lineWidth:1))
                PencilExampleNib().fill(Color(white:0.78)).frame(height:p.size.width*1.6)
                    .overlay(alignment:.bottom) { Circle().fill(.black).frame(width:2,height:2) }
            }.shadow(color:.black.opacity(0.14),radius:3,x:2,y:2)
        }
    }
}
private struct PencilExampleNib: Shape {
    func path(in rect:CGRect) -> Path { Path { p in p.move(to:CGPoint(x:rect.minX,y:rect.minY));p.addLine(to:CGPoint(x:rect.maxX,y:rect.minY));p.addLine(to:CGPoint(x:rect.midX,y:rect.maxY));p.closeSubpath() } }
}
