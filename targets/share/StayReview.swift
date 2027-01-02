import Foundation
import ImageIO
import KinwallKit
import SwiftUI
import UIKit

/// A listing to check before adding it to one of the family's trips.
struct StayReview: View {
  @State private var form: Share.StayReview
  @State private var link: String
  @State private var working = false
  @State private var needsRefresh = false
  @State private var notice: String?
  @State private var choosingTrip = false
  @State private var failedPhotoAddress: String?
  @FocusState private var nameFocused: Bool
  let refresh: () async -> Share.StayOutcome
  let saved: (String) -> Void
  let other: (Share.Kind) -> Void
  let openTrips: (String) -> Void
  let cancel: () -> Void

  init(stay: Share.StayPreview, link: String, refresh: @escaping () async -> Share.StayOutcome,
       saved: @escaping (String) -> Void, other: @escaping (Share.Kind) -> Void,
       openTrips: @escaping (String) -> Void, cancel: @escaping () -> Void) {
    _form = State(initialValue: Share.StayReview(stay))
    _link = State(initialValue: link)
    self.refresh = refresh
    self.saved = saved
    self.other = other
    self.openTrips = openTrips
    self.cancel = cancel
  }

  var body: some View {
    NavigationStack {
      List {
        listing
        if let trip = form.trip {
          Section {
            Button {
              nameFocused = false
              choosingTrip = true
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 4) {
                  Text("Trip").font(.subheadline).foregroundStyle(.secondary)
                  Text(trip.title).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.forward")
                  .font(.footnote.weight(.semibold))
                  .foregroundStyle(.secondary)
                  .accessibilityHidden(true)
              }
              .frame(minHeight: 44, alignment: .leading)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Trip")
            .accessibilityValue(trip.title)
            if let group = trip.group, trip.already == nil || trip.already?.groupId == group.id {
              VStack(alignment: .leading, spacing: 4) {
                Text("Stay group").font(.subheadline).foregroundStyle(.secondary)
                Text(group.label).fixedSize(horizontal: false, vertical: true)
              }
              .accessibilityElement(children: .combine)
            } else if trip.already == nil {
              Text("Kinwall will make a new stay group.")
            }
          }
        } else {
          Section { Text("No current or upcoming trips.") }
        }
        Section {
          Menu {
            Button("Outing") { other(.outing) }
            Button("Restaurant") { other(.restaurant) }
            Button("Place") { other(.place) }
            Button("Recipe") { other(.recipe) }
            Button("Book") { other(.book) }
            Button("Event") { other(.event) }
          } label: {
            Text("Choose another share type").frame(minHeight: 44)
          }
        }
      }
      .scrollDismissesKeyboard(.interactively)
      .disabled(working)
      .safeAreaInset(edge: .bottom) {
        if !nameFocused { actionBar }
      }
      .navigationDestination(isPresented: $choosingTrip) {
        StayTripPicker(trips: form.preview.trips, selection: form.tripId) { id in
          nameFocused = false
          form.tripId = id
        }
      }
      .onChange(of: notice) { _, message in
        if let message { UIAccessibility.post(notification: .announcement, argument: message) }
      }
      .navigationTitle("Add to a trip")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") { nameFocused = false }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button(action: cancel) { Image(systemName: "xmark") }.accessibilityLabel("Cancel").disabled(working)
        }
      }
    }
  }

  private var listing: some View {
    Section {
      let preview = form.preview
      let listing = preview.listing
      if let imageUrl = listing.imageUrl, imageUrl != failedPhotoAddress {
        StayPhoto(address: imageUrl) { failedPhotoAddress = imageUrl }
          .id(imageUrl)
      }
      if !preview.read { Text("Kinwall couldn't read the listing. You can enter its name.").foregroundStyle(.secondary) }
      VStack(alignment: .leading, spacing: 4) {
        Text("Name").font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
        TextField("Name", text: $form.name)
          .focused($nameFocused)
          .submitLabel(.done)
          .onSubmit { nameFocused = false }
          .accessibilityLabel("Name")
          .font(.title3.bold())
          .frame(minHeight: 44)
      }
      if form.name.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > 200 {
        Text("Use 200 characters or fewer for the name.").foregroundStyle(.secondary)
      }
      if let town = listing.town, !town.isEmpty { Text(town) }
      if let checkIn = Share.stayDateLabel(preview.checkIn) { Text("Check in \(checkIn)") }
      if let checkOut = Share.stayDateLabel(preview.checkOut) { Text("Check out \(checkOut)") }
      if let price = listing.price, let amount = price.formattedAmount() {
        Text(priceLabel(amount, basis: price.basis))
        if let context = price.context, !context.isEmpty {
          Text(context).font(.subheadline).foregroundStyle(.secondary)
        }
      }
      if let sleeps = listing.sleeps { Text("Sleeps \(sleeps)") }
    }
  }

  private var actionBar: some View {
    VStack(spacing: 8) {
      if let notice { Label(notice, systemImage: "info.circle").font(.subheadline) }
      if working {
        ProgressView().frame(maxWidth: .infinity, minHeight: 44).accessibilityLabel("Working")
      } else if needsRefresh {
        primary("Try again") { Task { await updatePreview() } }
      } else if form.trip == nil {
        primary("Open Trips") { openTrips(link) }
      } else if form.trip?.already != nil {
        Label("Already in this trip", systemImage: "checkmark.circle").frame(maxWidth: .infinity, minHeight: 44)
      } else if form.saveRequest != nil {
        primary("Add") { Task { await add() } }
      } else {
        Button {} label: {
          Text("Add").bold()
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(Color(uiColor: .secondaryLabel))
            .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(true)
      }
    }
    .padding(.horizontal)
    .padding(.vertical, 8)
    .background(.bar)
  }

  private func primary(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(action: action) { Text(title).bold().frame(maxWidth: .infinity, minHeight: 44) }
      .buttonStyle(.borderedProminent)
      .tint(.kinwallAction)
      .foregroundStyle(.white)
  }

  private func priceLabel(_ amount: String, basis: Share.StayPrice.Basis?) -> LocalizedStringKey {
    switch basis {
    case .night: "\(amount) per night"
    case .stay: "\(amount) per stay"
    case .week: "\(amount) per week"
    case .person: "\(amount) per person"
    case nil: "\(amount)"
    }
  }

  @MainActor private func add() async {
    guard !working, !needsRefresh, let request = form.saveRequest else { return }
    working = true
    defer { working = false }
    notice = nil
    switch await Share.sendStay(request) {
    case .saved(_, let summary): saved(summary)
    case .changed:
      needsRefresh = true
      await refreshTrips()
    case .regular(.failed(let message)): notice = message
    default: notice = "Couldn't add the stay. Try again."
    }
  }

  @MainActor private func updatePreview() async {
    guard !working else { return }
    working = true
    defer { working = false }
    await refreshTrips()
  }

  @MainActor private func refreshTrips() async {
    nameFocused = false
    switch await refresh() {
    case .preview(let preview, let updatedLink):
      if preview.listing.imageUrl != form.preview.listing.imageUrl { failedPhotoAddress = nil }
      form.refresh(preview)
      link = updatedLink
      needsRefresh = false
      notice = "The trip changed. Check the trip and stay group before adding."
    case .regular(.failed(let message)): notice = message
    default: notice = "Couldn't refresh the trips. Try again."
    }
  }
}

private struct StayTripPicker: View {
  let trips: [Share.StayTrip]
  let selection: String?
  let choose: (String) -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    List(trips) { trip in
      Button {
        choose(trip.id)
        dismiss()
      } label: {
        HStack {
          VStack(alignment: .leading, spacing: 4) {
            Text(trip.title).foregroundStyle(.primary)
            if let dates = trip.dateLabel() {
              Text(dates).font(.subheadline).foregroundStyle(.secondary)
            }
          }
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          Spacer()
          if trip.id == selection {
            Image(systemName: "checkmark").foregroundStyle(Color.accentColor).accessibilityHidden(true)
          }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(trip.id == selection ? .isSelected : [])
    }
    .navigationTitle("Choose a trip")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// The site's public image uses a separate session without the app's credentials or cookies.
private struct StayPhoto: View {
  let address: String
  let failed: () -> Void
  @State private var image: UIImage?

  private final class PublicHTTPS: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
      completionHandler(Self.allows(request.url) ? request : nil)
    }

    static func allows(_ url: URL?) -> Bool {
      url?.scheme == "https" && url?.host != nil && url?.user == nil && url?.password == nil
    }
  }

  var body: some View {
    Rectangle()
      .fill(Color(uiColor: .secondarySystemFill))
      .frame(height: 180)
      .overlay {
        if let image { Image(uiImage: image).resizable().scaledToFill() }
      }
      .clipped()
      .listRowInsets(EdgeInsets())
      .accessibilityHidden(true)
      .task {
        guard image == nil else { return }
        let loaded = await load()
        guard !Task.isCancelled else { return }
        if let loaded {
          image = loaded
        } else {
          failed()
        }
      }
  }

  @MainActor private func load() async -> UIImage? {
    guard let url = URL(string: address), PublicHTTPS.allows(url) else { return nil }
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 15
    let session = URLSession(configuration: config, delegate: PublicHTTPS(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    guard let (file, response) = try? await session.download(from: url) else { return nil }
    defer { try? FileManager.default.removeItem(at: file) }
    guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200,
          let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 8_000_000,
          let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 800
          ] as CFDictionary) else { return nil }
    return UIImage(cgImage: thumbnail)
  }
}
