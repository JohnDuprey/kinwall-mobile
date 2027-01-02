import Testing
@testable import KinwallKit

@Suite struct MedicineTitleTests {
    @Test func splitsOffTheCount() {
        let t = MedicineTitle("Time for Maya's medicine · +1 more")
        #expect(t.headline == "Time for Maya's medicine" && t.more == "+1 more")
    }
    @Test func keepsAKidsNameAndTime() {
        let t = MedicineTitle("Leo · 8:00 AM medicine · +2 weitere")
        #expect(t.headline == "Leo · 8:00 AM medicine" && t.more == "+2 weitere")
    }
    @Test func oneDoseHasNoCount() {
        for title in ["Time for Maya's medicine", "Leo · Vitamin D", "Leo · +D drops", "Open Kinwall to see this"] {
            #expect(MedicineTitle(title).more == nil && MedicineTitle(title).headline == title)
        }
    }
}
