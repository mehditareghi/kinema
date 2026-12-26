import SwiftUI

struct KinemaSkeletonBlock: View {
    var width: CGFloat? = nil
    let height: CGFloat
    var radius: CGFloat = 8

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(KinemaTheme.raisedBackground)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(0.35), lineWidth: 0.6)
            }
            .frame(width: width, height: height)
    }
}

private struct KinemaSkeletonPulse: ViewModifier {
    @State private var dimmed = false

    func body(content: Content) -> some View {
        content
            .opacity(dimmed ? 0.58 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    dimmed = true
                }
            }
    }
}

extension View {
    func kinemaSkeletonPulse() -> some View {
        modifier(KinemaSkeletonPulse())
    }
}

struct PlaybillSkeletonRow: View {
    var thumbnailWidth: CGFloat = 84
    var thumbnailHeight: CGFloat = 47
    var titleWidth: CGFloat = 160
    var subtitleWidth: CGFloat = 110
    var showsTrailingCircle: Bool = true

    var body: some View {
        HStack(spacing: 12) {
            KinemaSkeletonBlock(width: thumbnailWidth, height: thumbnailHeight, radius: 8)
            VStack(alignment: .leading, spacing: 6) {
                KinemaSkeletonBlock(width: titleWidth, height: 10, radius: 4)
                KinemaSkeletonBlock(width: subtitleWidth, height: 8, radius: 4)
                KinemaSkeletonBlock(width: subtitleWidth * 0.7, height: 8, radius: 4)
            }
            Spacer(minLength: 0)
            if showsTrailingCircle {
                Circle()
                    .fill(KinemaTheme.raisedBackground)
                    .frame(width: 34, height: 34)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.55), lineWidth: 0.6)
        }
    }
}

struct PlaybillTimelineSkeleton: View {
    var padded: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(0..<2, id: \.self) { section in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        KinemaSkeletonBlock(width: 150, height: 18, radius: 5)
                        Spacer(minLength: 0)
                        KinemaSkeletonBlock(width: 34, height: 22, radius: 11)
                    }
                    KinemaSkeletonBlock(width: 250, height: 9, radius: 4)
                    VStack(spacing: 8) {
                        ForEach(0..<(section == 0 ? 3 : 2), id: \.self) { _ in
                            PlaybillSkeletonRow()
                        }
                    }
                }
            }
        }
        .padding(.horizontal, padded ? 28 : 0)
        .padding(.top, padded ? 18 : 0)
        .padding(.bottom, padded ? 44 : 0)
        .kinemaSkeletonPulse()
    }
}

struct PlaybillOnTheAirSkeleton: View {
    var padded: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                KinemaSkeletonBlock(width: 130, height: 18, radius: 5)
                KinemaSkeletonBlock(width: 280, height: 9, radius: 4)
            }
            VStack(alignment: .leading, spacing: 10) {
                KinemaSkeletonBlock(width: 90, height: 9, radius: 4)
                VStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { _ in
                        PlaybillSkeletonRow(showsTrailingCircle: false)
                    }
                }
            }
        }
        .padding(.horizontal, padded ? 28 : 0)
        .padding(.top, padded ? 16 : 0)
        .padding(.bottom, padded ? 44 : 0)
        .kinemaSkeletonPulse()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PlaybillMyPlaybillSkeleton: View {
    private let columns = [GridItem(.adaptive(minimum: 320, maximum: 560), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                KinemaSkeletonBlock(width: 150, height: 18, radius: 5)
                Spacer(minLength: 0)
                KinemaSkeletonBlock(width: 82, height: 28, radius: 8)
            }
            KinemaSkeletonBlock(height: 30, radius: 8)
                .frame(maxWidth: 360, alignment: .leading)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(0..<6, id: \.self) { _ in
                    HStack(spacing: 12) {
                        KinemaSkeletonBlock(width: 44, height: 66, radius: 7)
                        VStack(alignment: .leading, spacing: 6) {
                            KinemaSkeletonBlock(width: 150, height: 11, radius: 4)
                            KinemaSkeletonBlock(height: 6, radius: 3)
                            KinemaSkeletonBlock(width: 120, height: 8, radius: 4)
                        }
                    }
                    .padding(11)
                    .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(KinemaTheme.hairline.opacity(0.5), lineWidth: 0.6)
                    }
                }
            }
        }
        .kinemaSkeletonPulse()
    }
}

struct PlaybillListsSkeleton: View {
    private let columns = [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    KinemaSkeletonBlock(width: 210, height: 20, radius: 5)
                    KinemaSkeletonBlock(width: 320, height: 9, radius: 4)
                }
                Spacer(minLength: 0)
                KinemaSkeletonBlock(width: 86, height: 30, radius: 8)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    KinemaSkeletonBlock(width: 130, height: 18, radius: 5)
                    Spacer(minLength: 0)
                    KinemaSkeletonBlock(width: 70, height: 12, radius: 4)
                }
                KinemaSkeletonBlock(width: 250, height: 9, radius: 4)
                VStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { _ in
                        PlaybillSkeletonRow(
                            thumbnailWidth: 42,
                            thumbnailHeight: 63,
                            titleWidth: 190,
                            subtitleWidth: 130,
                            showsTrailingCircle: false
                        )
                        .background(Color.clear)
                    }
                }
                .padding(8)
                .background(KinemaTheme.cardBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(KinemaTheme.hairline.opacity(0.55), lineWidth: 0.6)
                }
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(0..<4, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: -14) {
                            ForEach(0..<3, id: \.self) { _ in
                                KinemaSkeletonBlock(width: 46, height: 69, radius: 7)
                            }
                            Spacer(minLength: 0)
                        }
                        KinemaSkeletonBlock(width: 140, height: 12, radius: 4)
                        KinemaSkeletonBlock(width: 180, height: 8, radius: 4)
                    }
                    .padding(14)
                    .background(KinemaTheme.cardBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(KinemaTheme.hairline.opacity(0.55), lineWidth: 0.6)
                    }
                }
            }
        }
        .kinemaSkeletonPulse()
    }
}

struct PlaybillDiscoverRailsSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    KinemaSkeletonBlock(width: 170, height: 18, radius: 5)
                    KinemaSkeletonBlock(width: 230, height: 9, radius: 4)
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(0..<4, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 7) {
                                KinemaSkeletonBlock(width: 96, height: 144, radius: 12)
                                KinemaSkeletonBlock(width: 86, height: 10, radius: 4)
                                KinemaSkeletonBlock(width: 58, height: 8, radius: 4)
                            }
                            .frame(width: 96, alignment: .topLeading)
                        }
                    }
                }
            }
        }
        .kinemaSkeletonPulse()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PlaybillDiscoverRowsSkeleton: View {
    var rows: Int = 3

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<rows, id: \.self) { _ in
                PlaybillSkeletonRow(
                    thumbnailWidth: 40,
                    thumbnailHeight: 60,
                    titleWidth: 190,
                    subtitleWidth: 140,
                    showsTrailingCircle: false
                )
            }
        }
        .kinemaSkeletonPulse()
    }
}

struct PlaybillReelSkeleton: View {
    var padded: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            KinemaSkeletonBlock(width: 160, height: 24, radius: 6)
            VStack(alignment: .leading, spacing: 12) {
                KinemaSkeletonBlock(width: 120, height: 16, radius: 5)
                HStack(spacing: 12) {
                    ForEach(0..<3, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            KinemaSkeletonBlock(width: 42, height: 24, radius: 5)
                            KinemaSkeletonBlock(width: 78, height: 8, radius: 4)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
            KinemaSkeletonBlock(height: 120, radius: 14)
            KinemaSkeletonBlock(height: 190, radius: 14)
            KinemaSkeletonBlock(height: 150, radius: 14)
        }
        .padding(.horizontal, padded ? 28 : 0)
        .padding(.top, padded ? 18 : 0)
        .padding(.bottom, padded ? 44 : 0)
        .kinemaSkeletonPulse()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
