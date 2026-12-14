import Foundation
import CoreGraphics
import ImageIO
let rgb=CGColorSpaceCreateDeviceRGB()
func color(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat)->CGColor {CGColor(red:r,green:g,blue:b,alpha:1)}
for sz in [16,32,128,256,512] {
    for scale in [1,2] {
        let n=sz*scale
        let ctx=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let base=CGPath(roundedRect:CGRect(x:60,y:60,width:904,height:904),cornerWidth:215,cornerHeight:215,transform:nil)
        ctx.addPath(base)
        ctx.clip()
        let g=CGGradient(colorsSpace:rgb,colors:[color(0.12,0.51,1),color(0.09,0.17,0.59)] as CFArray,locations:[0,1])!
        ctx.drawLinearGradient(g,start:CGPoint(x:135,y:940),end:CGPoint(x:850,y:60),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        ctx.setLineCap(.round)
        ctx.setLineWidth(82)
        ctx.setStrokeColor(color(0.92,0.98,1))
        ctx.move(to:CGPoint(x:234,y:355))
        ctx.addLine(to:CGPoint(x:234,y:493))
        ctx.addCurve(to:CGPoint(x:790,y:493),control1:CGPoint(x:234,y:855),control2:CGPoint(x:790,y:855))
        ctx.addLine(to:CGPoint(x:790,y:355))
        ctx.strokePath()
        ctx.setStrokeColor(color(0.35,0.99,0.83))
        ctx.setLineWidth(69)
        ctx.move(to:CGPoint(x:395,y:381));ctx.addLine(to:CGPoint(x:623,y:381))
        ctx.move(to:CGPoint(x:513,y:491));ctx.addLine(to:CGPoint(x:623,y:381));ctx.addLine(to:CGPoint(x:513,y:271))
        ctx.strokePath()
        let end=scale==1 ? "":"@2x"
        let u=URL(fileURLWithPath:"build/AppIcon.iconset/icon_\(sz)x\(sz)\(end).png")
        let dst=CGImageDestinationCreateWithURL(u as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(dst,ctx.makeImage()!,nil)
        guard CGImageDestinationFinalize(dst) else {fatalError()}
    }
}
