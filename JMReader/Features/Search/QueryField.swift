// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit

enum SearchEdit {
    // UITextInput positions are UTF-16 offsets. Only replace an unfinished operator.
    static func insert(_ token:String,into text:String,selection:NSRange)->(String,Int) {
        let raw=text as NSString
        var left=raw.substring(to:selection.location)
        let right=raw.substring(from:NSMaxRange(selection))
        if left.hasSuffix(" +") || left.hasSuffix(" -") { left.removeLast() }
        while left.last==" " { left.removeLast() }
        if left.isEmpty { return (text,selection.location) }
        left+=" "+token
        return (left+right,(left as NSString).length)
    }
}

struct QueryField:UIViewRepresentable {
    @Binding var text:String
    @Binding var focused:Bool
    let submit:(String)->Void
    func makeCoordinator()->Handler { Handler(self) }
    func makeUIView(context:Context)->UITextField {
        let field=UITextField()
        let handler=context.coordinator
        handler.field=field
        field.placeholder="搜漫画名、作者、标签"
        field.accessibilityIdentifier="jm-query"
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.smartDashesType = .no
        field.autocapitalizationType = .none
        field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        field.delegate=handler
        field.addTarget(handler,action:#selector(Handler.changed),for:.editingChanged)
        let bar=UIToolbar(frame:CGRect(x:0,y:0,width:320,height:LayoutMetrics.button))
        bar.tintColor = .systemBlue
        field.tintColor = .systemBlue
        var buttons=[UIBarButtonItem.flexibleSpace()]
        for (symbol,token,name) in [("plus","+","同时包含"),("minus","-","排除"),("divide","","或者")] {
            let button=UIButton(type:.system)
            button.tintColor = .systemBlue
            button.frame=CGRect(x:0,y:0,width:60,height:LayoutMetrics.button)
            if token.isEmpty {
                button.setTitle("/",for:.normal)
                button.titleLabel?.font = .systemFont(ofSize:22,weight:.medium)
            } else { button.setImage(UIImage(systemName:symbol),for:.normal) }
            button.accessibilityLabel=name
            button.accessibilityIdentifier="query-"+symbol
            button.showsLargeContentViewer=true
            button.largeContentTitle=name
            button.addInteraction(UILargeContentViewerInteraction())
            button.addAction(UIAction { [weak handler] _ in handler?.insert(token) },for:.touchUpInside)
            button.menu=UIMenu(children:[UIAction(title:name) { [weak handler] _ in handler?.insert(token) }])
            buttons.append(UIBarButtonItem(customView:button))
            buttons.append(.flexibleSpace())
        }
        bar.items=buttons
        field.inputAccessoryView=bar
        return field
    }
    func updateUIView(_ field:UITextField,context:Context) {
        context.coordinator.parent=self
        if field.markedTextRange==nil && field.text != text { field.text=text }
        if !focused && field.isFirstResponder { field.resignFirstResponder() }
    }
    @MainActor final class Handler:NSObject,UITextFieldDelegate {
        var parent:QueryField
        weak var field:UITextField?
        init(_ parent:QueryField) { self.parent=parent }
        @objc func changed() {
            if let field,field.markedTextRange==nil { parent.text=field.text ?? "" }
        }
        func textFieldDidBeginEditing(_ textField:UITextField) { parent.focused=true }
        func textFieldDidEndEditing(_ textField:UITextField) { parent.focused=false }
        func textFieldShouldReturn(_ textField:UITextField)->Bool {
            guard textField.markedTextRange==nil else { return false }
            parent.submit(textField.text ?? "")
            return false
        }
        func insert(_ token:String) {
            guard let field,field.markedTextRange==nil,let range=field.selectedTextRange else { return }
            let origin=field.beginningOfDocument
            let selection=NSRange(location:field.offset(from:origin,to:range.start),length:field.offset(from:range.start,to:range.end))
            let (value,cursor)=SearchEdit.insert(token,into:field.text ?? "",selection:selection)
            field.text=value
            if let end=field.position(from:field.beginningOfDocument,offset:cursor) {
                field.selectedTextRange=field.textRange(from:end,to:end)
            }
            changed()
        }
    }
}

struct TopicLayout:Layout {
    func layout(_ views:Subviews,_ width:CGFloat)->([CGPoint],CGFloat) {
        var x:CGFloat=0,y:CGFloat=0,h:CGFloat=0
        var points=[CGPoint]()
        for view in views {
            let size=view.sizeThatFits(.unspecified)
            if x>0 && x+size.width>width { x=0; y+=h+6; h=0 }
            points.append(CGPoint(x:x,y:y))
            h=max(h,size.height); x+=size.width+8
        }
        return (points,y+h)
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ())->CGSize {
        let w=proposal.width ?? 320
        return CGSize(width:w,height:layout(subviews,w).1)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        for (view,p) in zip(subviews,layout(subviews,bounds.width).0) {
            view.place(at:CGPoint(x:p.x+bounds.minX,y:p.y+bounds.minY),proposal:ProposedViewSize(width:bounds.width,height:nil))
        }
    }
}
