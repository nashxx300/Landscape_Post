import Foundation
import PhotoSortCore

/// Abbildung zwischen den Inspektor-Einstellungen (`PhotobookSettingsDraft`) und `CurationOptions`.
/// Felder, die der Inspektor nicht kennt (Motiv-Schwellen, Serienfenster …), bleiben aus der Basis erhalten.
extension PhotobookSettingsDraft {
    /// Draft aus Optionen. `dateBounds` (EXIF-Bereich der analysierten Fotos) füllt einen noch leeren Zeitraum vor.
    init(options o: CurationOptions, sources: [Source] = [], dateBounds: ClosedRange<Date>? = nil, now: Date = .now) {
        self.init(
            sources: sources,
            includeSubfolders: o.includeSubfolders,
            excludeVideos: o.excludeVideos,
            limitToDateRange: o.limitToDateRange,
            dateRangeStart: o.dateRangeStart ?? dateBounds?.lowerBound ?? now,
            dateRangeEnd: o.dateRangeEnd ?? dateBounds?.upperBound ?? now,
            keepPhotosWithoutDate: o.keepPhotosWithoutEXIFDate,
            mustHaveTarget: o.mustHaveCount,
            niceTarget: o.niceCount,
            additionalTarget: o.additionalCount,
            phoneShareAutomatic: o.phoneShareOverride == nil,
            phoneShare: o.phoneShareOverride ?? 0.25,
            balanceByDay: o.balanceByDay,
            clusterSimilarMotifs: o.clusterSimilarMotifs,
            respectRatings: o.respectRatings,
            preferFaces: o.preferFaces,
            utilityToRest: o.utilityToRest,
            preferRAWOverJPEG: o.preferRAWOverJPEG
        )
    }

    /// Optionen mit den Werten dieses Drafts; alles, was der Draft nicht abbildet, kommt aus `base`.
    func applying(to base: CurationOptions) -> CurationOptions {
        var o = base
        o.includeSubfolders = includeSubfolders
        o.excludeVideos = excludeVideos
        o.limitToDateRange = limitToDateRange
        if limitToDateRange {
            o.dateRangeStart = dateRangeStart
            o.dateRangeEnd = max(dateRangeEnd, dateRangeStart)
        }
        o.keepPhotosWithoutEXIFDate = keepPhotosWithoutDate
        o.mustHaveCount = mustHaveTarget
        o.niceCount = niceTarget
        o.additionalCount = additionalTarget
        o.phoneShareOverride = phoneShareAutomatic ? nil : phoneShare
        o.balanceByDay = balanceByDay
        o.clusterSimilarMotifs = clusterSimilarMotifs
        o.respectRatings = respectRatings
        o.preferFaces = preferFaces
        o.utilityToRest = utilityToRest
        o.preferRAWOverJPEG = preferRAWOverJPEG
        return o
    }
}

extension PhotobookResultSummary {
    init(_ r: CurationResult) {
        self.init(
            totalIncluded: r.totalIncluded,
            phonePhotoCount: r.phonePhotoCount,
            phoneMustHave: r.phoneCountsByTier[.mustHave] ?? 0,
            phoneNice: r.phoneCountsByTier[.nice] ?? 0,
            phoneAdditional: r.phoneCountsByTier[.additional] ?? 0,
            excludedByDate: r.excludedByDateCount,
            utilityCount: r.utilityCount,
            clusterCount: r.clusterCount
        )
    }
}
