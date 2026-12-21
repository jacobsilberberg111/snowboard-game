import SwiftUI

struct HowToView: View {
    let back: () -> Void
    var openLab: (() -> Void)? = nil

    // Keep lines <= 26 characters so they fit small phones.
    private let sections: [(String, String)] = [
        ("CAN'T FLIP?", "OPEN TRICK LAB (MENU)\nPRACTICE WITH LIVE FEEDBACK\nIT SHOWS WHAT THE GAME SEES"),
        ("RIDE", "HOLD PHONE LIKE A BOARD\nSCREEN UP, TOP = NOSE\nTILT L / R TO CARVE\nTIP TOP AWAY = TUCK\nTIP TOP BACK = BRAKE"),
        ("OLLIE", "FLICK THE PHONE UP\nSHORT AND SHARP\nBIGGER FLICK = BIGGER POP"),
        ("KICKERS", "SLOW-MO HITS AT THE LIP\nTOSS THE PHONE + CATCH IT\nSPIN IT FLAT = 180/360/540\nEND OVER END = FLIP\nBARREL ROLL = WILDCAT\nMIX THEM = CORKS, RODEOS\nWONKY CATCH = SKETCHY\nWAY OFF = YOU BAIL"),
        ("GRABS", "STRAIGHT AIRS ONLY\nHOLD A SCREEN ZONE\nTOP = NOSE  BOTTOM = TAIL\nSIDES = INDY / MELON\nNOT DURING SPINS OR TOSSES\nLET GO BEFORE YOU LAND"),
        ("RAILS", "OLLIE ONTO THE RAIL\nSTRAIGHT = 50-50\nTURN PHONE 90 FLAT =\nBOARDSLIDE / LIPSLIDE\nKEEP IT STEADY, TILT TO\nBALANCE OR YOU STACK IT"),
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
                HStack(spacing: 12) {
                    if let openLab {
                        PixelButton(title: "TRICK LAB", pixel: 3, tint: Palette.hot.opacity(0.7), action: openLab)
                    }
                    PixelButton(title: "BACK", pixel: 4, action: back)
                }
                .frame(height: 64)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 20)
        }
    }
}
