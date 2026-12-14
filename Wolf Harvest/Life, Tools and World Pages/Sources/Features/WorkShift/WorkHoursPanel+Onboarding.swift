import Foundation
import SwiftUI
import PhotosUI
#if canImport(HealthKit) && !os(macOS)
import HealthKit
#elseif canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import UserNotifications
import WidgetKit
import CoreText
import UniformTypeIdentifiers
#if canImport(ActivityKit) && !os(macOS)
import ActivityKit
#elseif canImport(AppKit)
import AppKit
#endif
import CoreTransferable

extension WorkHoursPanel {
    @ViewBuilder
    func onboardingProgressHeader() -> some View {
        HStack(spacing: 8) {
            ForEach(1...3, id: \.self) { step in
                Capsule()
                    .fill(step <= onboardingStep ? theme.accent : theme.accent.opacity(0.18))
                    .frame(height: 5)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    @ViewBuilder
    func onboardingScheduleStep() -> some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("📅")
                    .font(.system(size: 44))
                Text("Step 1: Your Schedule")
                    .font(scaledFont(22, weight: .black))
                Text("Upload a picture of your work schedule and Wolf will create your upcoming shifts automatically.")
                    .font(scaledFont(13, weight: .regular))
                    .foregroundColor(theme.accent.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            if onboardingIsProcessing {
                HStack(spacing: 8) {
                    ProgressView()
                    premiumShimmerText("Analyzing…", font: scaledFont(12, weight: .regular), colors: [theme.accent, theme.main, theme.accent])
                }
                .padding(.vertical, 8)
            }

            if !onboardingScheduleStatus.isEmpty {
                Text(onboardingScheduleStatus)
                    .font(scaledFont(12, weight: .regular))
                    .foregroundColor(theme.accent.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            if !onboardingParsedShifts.isEmpty {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(onboardingParsedShifts) { shift in
                            HStack {
                                Text(shift.date.formatted(date: .abbreviated, time: .omitted))
                                    .font(scaledFont(13, weight: .semibold))
                                Spacer()
                                Text("\(shift.startTime.formatted(date: .omitted, time: .shortened)) – \(shift.endTime.formatted(date: .omitted, time: .shortened))")
                                    .font(scaledFont(12, weight: .regular))
                                    .foregroundColor(theme.accent.opacity(0.7))
                            }
                            .padding(10)
                            .harvestInnerTile(theme, corner: 10)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }

            VStack(spacing: 10) {
                if onboardingParsedShifts.isEmpty {
                    Button {
                        #if os(macOS)
                        onboardingPhotoTarget = .schedule
                        onboardingPhotoItem = nil
                        onboardingShowPhotoPicker = true
                        #else
                        onboardingShowSchedulePicker = true
                        #endif
                    } label: {
                        Label("Choose from Photos", systemImage: "photo")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(NeonButtonStyle(primary: true, theme: theme))

                    if isCameraAvailable {
                        Button {
                            onboardingShowScheduleCamera = true
                        } label: {
                            Label("Take Photo", systemImage: "camera.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(NeonButtonStyle(primary: false, theme: theme))
                    }

                    Button("Skip for now") {
                        withAnimation(WolfAnimation.layout) {
                            onboardingStep = 2
                        }
                    }
                    .font(scaledFont(12, weight: .regular))
                    .foregroundColor(theme.accent.opacity(0.65))
                } else {
                    Button {
                        onboardingCommitSchedule()
                    } label: {
                        Label("Continue", systemImage: "arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(NeonButtonStyle(primary: true, theme: theme))
                }
            }
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    func onboardingPayStubStep() -> some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("💵")
                    .font(.system(size: 44))
                Text("Step 2: A Recent Pay Stub")
                    .font(scaledFont(22, weight: .black))
                Text("Upload one recent pay stub and Wolf will learn your hourly rate, tips, and take-home ratio.")
                    .font(scaledFont(13, weight: .regular))
                    .foregroundColor(theme.accent.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            if onboardingIsProcessing {
                HStack(spacing: 8) {
                    ProgressView()
                    premiumShimmerText("Analyzing…", font: scaledFont(12, weight: .regular), colors: [theme.accent, theme.main, theme.accent])
                }
                .padding(.vertical, 8)
            }

            if !onboardingPayStubStatus.isEmpty {
                Text(onboardingPayStubStatus)
                    .font(scaledFont(12, weight: .regular))
                    .foregroundColor(theme.accent.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            if let parsed = onboardingParsedPayStub {
                VStack(alignment: .leading, spacing: 8) {
                    onboardingPayStubFieldRow("Hours", parsed.hours)
                    onboardingPayStubFieldRow("Gross Wages", parsed.grossWages.map { "$\($0)" })
                    onboardingPayStubFieldRow("Tips", parsed.tips.map { "$\($0)" })
                    onboardingPayStubFieldRow("Taxes/Deductions", parsed.taxesAndDeductions.map { "$\($0)" })
                    onboardingPayStubFieldRow("Net Pay", parsed.netPay.map { "$\($0)" })
                }
                .padding(12)
                .harvestInnerTile(theme, corner: 12)
            }

            VStack(spacing: 10) {
                if onboardingParsedPayStub == nil {
                    Button {
                        #if os(macOS)
                        onboardingPhotoTarget = .payStub
                        onboardingPhotoItem = nil
                        onboardingShowPhotoPicker = true
                        #else
                        onboardingShowPayStubPicker = true
                        #endif
                    } label: {
                        Label("Choose from Photos", systemImage: "photo")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(NeonButtonStyle(primary: true, theme: theme))

                    if isCameraAvailable {
                        Button {
                            onboardingShowPayStubCamera = true
                        } label: {
                            Label("Take Photo", systemImage: "camera.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(NeonButtonStyle(primary: false, theme: theme))
                    }

                    Button("Skip for now") {
                        withAnimation(WolfAnimation.layout) {
                            onboardingStep = 3
                        }
                    }
                    .font(scaledFont(12, weight: .regular))
                    .foregroundColor(theme.accent.opacity(0.65))
                } else {
                    Button {
                        onboardingCommitPayStub()
                    } label: {
                        Label("Continue", systemImage: "arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(NeonButtonStyle(primary: true, theme: theme))
                }
            }
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    func onboardingPayStubFieldRow(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title)
                .font(scaledFont(12, weight: .regular))
                .foregroundColor(theme.accent.opacity(0.7))
            Spacer()
            Text(value ?? "Not found")
                .font(scaledFont(13, weight: .semibold))
                .foregroundColor(value == nil ? theme.accent.opacity(0.4) : theme.main)
        }
    }

    @ViewBuilder
    func onboardingCompleteStep() -> some View {
        VStack(spacing: 18) {
            Text("🐺")
                .font(.system(size: 56))
            Text("You're all set!")
                .font(scaledFont(24, weight: .black))
            Text("Wolf will now track your live earnings, predict your paycheck, and verify every pay stub automatically. The more you use it, the smarter it gets.")
                .font(scaledFont(13, weight: .regular))
                .foregroundColor(theme.accent.opacity(0.78))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            Button {
                completeOnboarding()
            } label: {
                Label("Start Using Wolf", systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(NeonButtonStyle(primary: true, theme: theme))
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    func onboardingSheet() -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                onboardingProgressHeader()

                ScrollView {
                    VStack {
                        if onboardingStep == 1 {
                            onboardingScheduleStep()
                        } else if onboardingStep == 2 {
                            onboardingPayStubStep()
                        } else {
                            onboardingCompleteStep()
                        }
                    }
                    .padding(.vertical, 20)
                }
            }
            .navigationTitle("Welcome to Wolf")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip") {
                        completeOnboarding()
                    }
                }
            }
            #if os(macOS)
            .photosPicker(isPresented: $onboardingShowPhotoPicker, selection: $onboardingPhotoItem, matching: .images)
            .onChange(of: onboardingPhotoItem) { _, newItem in
                guard let newItem, let target = onboardingPhotoTarget else { return }
                Task { @MainActor in
                    do {
                        guard let data = try await newItem.loadTransferable(type: Data.self) else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        guard onboardingPhotoItem == newItem, showOnboarding else { return }
                        onboardingPhotoItem = nil
                        switch target {
                        case .schedule: onboardingProcessScheduleImage(data)
                        case .payStub: onboardingProcessPayStubImage(data)
                        }
                    } catch {
                        guard onboardingPhotoItem == newItem, showOnboarding else { return }
                        onboardingPhotoItem = nil
                        let message = "Couldn't load that photo. Try another image."
                        switch target {
                        case .schedule: onboardingScheduleStatus = message
                        case .payStub: onboardingPayStubStatus = message
                        }
                    }
                }
            }
            #else
            .photosPicker(isPresented: $onboardingShowSchedulePicker, selection: $onboardingScheduleItem, matching: .images)
            .photosPicker(isPresented: $onboardingShowPayStubPicker, selection: $onboardingPayStubItem, matching: .images)
            #endif
            .fullScreenCover(isPresented: $onboardingShowScheduleCamera) {
                CameraCaptureView(
                    onCapture: { data in
                        onboardingShowScheduleCamera = false
                        onboardingProcessScheduleImage(data)
                    },
                    onCancel: { onboardingShowScheduleCamera = false }
                )
                .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $onboardingShowPayStubCamera) {
                CameraCaptureView(
                    onCapture: { data in
                        onboardingShowPayStubCamera = false
                        onboardingProcessPayStubImage(data)
                    },
                    onCancel: { onboardingShowPayStubCamera = false }
                )
                .ignoresSafeArea()
            }
            .onChange(of: onboardingScheduleItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        await MainActor.run {
                            onboardingScheduleItem = nil
                            onboardingProcessScheduleImage(data)
                        }
                    }
                }
            }
            .onChange(of: onboardingPayStubItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        await MainActor.run {
                            onboardingPayStubItem = nil
                            onboardingProcessPayStubImage(data)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled()
    }

}
