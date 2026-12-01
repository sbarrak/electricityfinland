import SwiftUI

struct ConsumptionView: View {
    @EnvironmentObject var store: PriceStore
    let range: ClosedRange<Date>
    var body: some View { Text("Consumption").padding() }
}
