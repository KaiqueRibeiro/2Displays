/// The version of 2Displays: the probe prints it, the apps' Info.plist gets it from here
/// (`scripts/empacotar` reads this line), and the tests check that they agree.
public enum TwoDisplays {
    public static let version = "0.10.0"
}
