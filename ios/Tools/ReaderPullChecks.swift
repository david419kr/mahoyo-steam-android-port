import Foundation

@main enum ReaderPullChecks {
    static func main() {
        let size = CGSize(width:948,height:406)
        for page in ReaderPull.Page.allCases {
            var opening = ReaderPull()
            opening.move(page.offset(-63))
            precondition(opening.page == nil)
            opening.move(page.offset(-64))
            precondition(opening.page == page && !opening.accepted)
            precondition(opening.position(size,closing:false) == page.offset(page.extent(size)-16))
            opening.move(page.offset(-128))
            precondition(opening.accepted)
            opening.move(page.offset(-170))
            opening.move(page.offset(-167))
            precondition(opening.accepted)
            opening.move(page.offset(-166))
            precondition(!opening.accepted)
            opening.move(page.offset(-171))
            precondition(opening.accepted)
            var close = ReaderPull()
            close.move(page.offset(-150),closing:page)
            precondition(close.page == nil)
            close.move(page.offset(145),closing:page)
            precondition(close.accepted && close.position(size,closing:true) == page.offset(145))
            close.move(page.offset(130),closing:page)
            precondition(!close.accepted)
        }
        var diagonal = ReaderPull()
        diagonal.move(CGPoint(x:150,y:130))
        precondition(diagonal.page == nil)
        print("Pull checks passed: four directions, preview, commit, reverse, jitter and diagonal")
    }
}
