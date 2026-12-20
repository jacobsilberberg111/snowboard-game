import SwiftUI

struct HowToView: View {
    let back: () -> Void

    // Keep lines <= 26 characters so they fit small phones.
    private let sections: [(String, String)] = [
        ("RIDE", "HOLD PHONE LIKE A BOARD\nSCREEN FACING YOU\nTILT L / R TO CARVE\nTIP TOP AWAY = TUCK\nTIP TOP BACK = BRAKE"),
        ("OLLIE", "JERK THE PHONE UP"),
        ("KICKERS", "SLOW-MO KICKS IN AT THE LIP\nTOSS + SPIN IT, CATCH IT\nFLAT SPIN = 180/360/540\nEND OVER END = BACKFLIP\nBARREL ROLL = WILDCAT\nMIX = CORKS + RODEOS\nWONKY CATCH = SKETCHY\nWAY OFF = STACKED IT"),
        ("GRABS", "NO TOSS = HOLD AN EDGE\nTOP = NOSE  BOTTOM = TAIL\nSIDES = INDY / MELON\nLET GO BEFORE YOU LAND"),
        ("RAILS", "OLLIE ONTO IT\nNO TURN = 50-50\nTURN PHONE 90 FLAT =\nBOARDSLIDE / LIPSLIDE\nTILT TO KEEP BALANCE"),
        ("TIP", "PLAY OVER A BED OR COUCH"),
    ]

    var body: some View {
        ZStack {
            NightBackdrop()
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                PixelText("HOW TO SHRED", pixel: 5, color: Palette.gold)
                    .padding(.top, 24)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(sections.indices, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 8) {
                                PixelText(sections[i].0, pixel: 3.5, color: Palette.aurora)
                                PixelText(sections[i].1, pixel: 1.8, color: Palette.snow)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(SteppedRect(step: 10).fill(Palette.ink.opacity(0.8)))
                }
                PixelButton(title: "BACK", pixel: 4, action: back)
                    .frame(height: 64)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 20)
        }
    }
}
