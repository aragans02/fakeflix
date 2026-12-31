import CoreGraphics

/// Fakeflix's spacing scale, in points, for padding, stack spacing and grid gutters.
public enum Spacing {
    /// 4 pt.
    public static let xxSmall: CGFloat = 4
    /// 8 pt.
    public static let xSmall: CGFloat = 8
    /// 12 pt.
    public static let small: CGFloat = 12
    /// 16 pt, the standard screen margin.
    public static let medium: CGFloat = 16
    /// 24 pt.
    public static let large: CGFloat = 24
    /// 32 pt.
    public static let xLarge: CGFloat = 32
    /// The space between a page's content and the window's sides: roomier on the Mac, where windows are wide.
    #if targetEnvironment(macCatalyst)
        public static let page: CGFloat = 56
        /// The same inside a panel, such as the Mac's music.
        public static let panel: CGFloat = 32
    #else
        public static let page: CGFloat = 16
        /// The same inside a panel, such as the Mac's music.
        public static let panel: CGFloat = 16
    #endif
}
