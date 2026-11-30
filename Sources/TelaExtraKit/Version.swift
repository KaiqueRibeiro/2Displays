/// The version of TelaExtra: the probe prints it, the apps' Info.plist gets it from here
/// (`scripts/empacotar` reads this line), and the tests check that they agree.
public enum TelaExtra {
    public static let version = "0.4.0"
}
