"""Generate the Xcode project for the iOS gateway app.

Data-driven so adding a Swift file only needs one line in SWIFT_FILES.
Object IDs are fixed strings, so regeneration is deterministic.
"""
import os

ROOT = r"C:\Users\76639\ios-gateway"
PROJ = os.path.join(ROOT, "WorkBuddyGateway.xcodeproj")

# (filename, fileRefId, buildFileId)
SWIFT_FILES = [
    ("WorkBuddyGatewayApp.swift", "BB00000000000000000001", "AA00000000000000000001"),
    ("GatewayEngine.swift",       "BB00000000000000000002", "AA00000000000000000002"),
    ("ContentView.swift",         "BB00000000000000000003", "AA00000000000000000003"),
    ("Theme.swift",               "BB00000000000000000006", "AA00000000000000000006"),
    ("AppSettings.swift",         "BB00000000000000000007", "AA00000000000000000007"),
    ("KeepAliveAudio.swift",      "BB00000000000000000008", "AA00000000000000000008"),
    ("SelfTest.swift",            "BB00000000000000000009", "AA00000000000000000009"),
    ("UpstreamConfig.swift",      "BB00000000000000000010", "AA00000000000000000010"),
    ("UpstreamClient.swift",      "BB00000000000000000011", "AA00000000000000000011"),
    ("AccountStore.swift",        "BB00000000000000000013", "AA00000000000000000013"),
    ("ExtraPages.swift",          "BB00000000000000000014", "AA00000000000000000014"),
    ("PromptInject.swift",        "BB00000000000000000015", "AA00000000000000000015"),
    ("RequestSanitizer.swift",    "BB00000000000000000016", "AA00000000000000000016"),
    ("IdentityProfile.swift",     "BB00000000000000000017", "AA00000000000000000017"),
    ("LoginFlow.swift",           "BB00000000000000000018", "AA00000000000000000018"),
    ("SafariView.swift",          "BB00000000000000000019", "AA00000000000000000019"),
]
FILE_INFO   = "BB00000000000000000004"
FILE_APPEXE = "BB00000000000000000005"

# Asset catalog (app icon). Resources, not Sources — one build file, one
# file reference, wired into the Resources phase.
FILE_ASSETS  = "BB00000000000000000012"
BUILD_ASSETS = "AA00000000000000000012"

GRP_MAIN     = "CC00000000000000000001"
GRP_SOURCES  = "CC00000000000000000002"
GRP_PRODUCTS = "CC00000000000000000003"

PH_SOURCES    = "DD00000000000000000001"
PH_FRAMEWORKS = "DD00000000000000000002"
PH_RESOURCES  = "DD00000000000000000003"

TARGET  = "EE00000000000000000001"
PROJECT = "EF00000000000000000001"

CL_PROJ      = "F000000000000000000001"
CL_TARGET    = "F000000000000000000002"
CFG_PROJ_D   = "F100000000000000000001"
CFG_PROJ_R   = "F100000000000000000002"
CFG_TGT_D    = "F100000000000000000003"
CFG_TGT_R    = "F100000000000000000004"

build_files = "\n".join(
    f'\t\t{bf} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fr} /* {name} */; }};'
    for name, fr, bf in SWIFT_FILES
)
file_refs = "\n".join(
    f'\t\t{fr} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = "<group>"; }};'
    for name, fr, bf in SWIFT_FILES
)
source_children = "\n".join(
    f'\t\t\t\t{fr} /* {name} */,' for name, fr, bf in SWIFT_FILES
)
source_build = "\n".join(
    f'\t\t\t\t{bf} /* {name} in Sources */,' for name, fr, bf in SWIFT_FILES
)

pbx = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
{build_files}
		{BUILD_ASSETS} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {FILE_ASSETS} /* Assets.xcassets */; }};
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
{file_refs}
		{FILE_INFO} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; }};
		{FILE_ASSETS} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>"; }};
		{FILE_APPEXE} /* WorkBuddyGateway.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = WorkBuddyGateway.app; sourceTree = BUILT_PRODUCTS_DIR; }};
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{PH_FRAMEWORKS} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{GRP_MAIN} = {{
			isa = PBXGroup;
			children = (
				{GRP_SOURCES} /* Sources */,
				{GRP_PRODUCTS} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{GRP_SOURCES} /* Sources */ = {{
			isa = PBXGroup;
			children = (
{source_children}
				{FILE_INFO} /* Info.plist */,
				{FILE_ASSETS} /* Assets.xcassets */,
			);
			path = Sources;
			sourceTree = "<group>";
		}};
		{GRP_PRODUCTS} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{FILE_APPEXE} /* WorkBuddyGateway.app */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{TARGET} /* WorkBuddyGateway */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {CL_TARGET} /* Build configuration list for PBXNativeTarget "WorkBuddyGateway" */;
			buildPhases = (
				{PH_SOURCES} /* Sources */,
				{PH_FRAMEWORKS} /* Frameworks */,
				{PH_RESOURCES} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = WorkBuddyGateway;
			productName = WorkBuddyGateway;
			productReference = {FILE_APPEXE} /* WorkBuddyGateway.app */;
			productType = "com.apple.product-type.application";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{PROJECT} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1500;
				LastUpgradeCheck = 1500;
				TargetAttributes = {{
					{TARGET} = {{
						CreatedOnToolsVersion = 15.0;
					}};
				}};
			}};
			buildConfigurationList = {CL_PROJ} /* Build configuration list for PBXProject "WorkBuddyGateway" */;
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
			);
			mainGroup = {GRP_MAIN};
			productRefGroup = {GRP_PRODUCTS} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{TARGET} /* WorkBuddyGateway */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{PH_RESOURCES} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{BUILD_ASSETS} /* Assets.xcassets in Resources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{PH_SOURCES} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{source_build}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		{CFG_PROJ_D} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = dwarf;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_TESTABILITY = YES;
				ENABLE_USER_SCRIPT_SANDBOXING = NO;
				GCC_OPTIMIZATION_LEVEL = 0;
				GCC_PREPROCESSOR_DEFINITIONS = (
					"DEBUG=1",
					"$(inherited)",
				);
				IPHONEOS_DEPLOYMENT_TARGET = 15.0;
				MTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
				ONLY_ACTIVE_ARCH = YES;
				SDKROOT = iphoneos;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
				SWIFT_VERSION = 5.0;
			}};
			name = Debug;
		}};
		{CFG_PROJ_R} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				ENABLE_NS_ASSERTIONS = NO;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_USER_SCRIPT_SANDBOXING = NO;
				IPHONEOS_DEPLOYMENT_TARGET = 15.0;
				MTL_ENABLE_DEBUG_INFO = NO;
				SDKROOT = iphoneos;
				SWIFT_COMPILATION_MODE = wholemodule;
				SWIFT_OPTIMIZATION_LEVEL = "-O";
				SWIFT_VERSION = 5.0;
				VALIDATE_PRODUCT = YES;
			}};
			name = Release;
		}};
		{CFG_TGT_D} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				CODE_SIGNING_ALLOWED = NO;
				CODE_SIGNING_REQUIRED = NO;
				CODE_SIGN_IDENTITY = "";
				CURRENT_PROJECT_VERSION = 1;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = Sources/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MARKETING_VERSION = 1.6.0;
				PRODUCT_BUNDLE_IDENTIFIER = com.workbuddy.gateway;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SWIFT_EMIT_LOC_STRINGS = NO;
				SWIFT_VERSION = 5.0;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Debug;
		}};
		{CFG_TGT_R} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				CODE_SIGNING_ALLOWED = NO;
				CODE_SIGNING_REQUIRED = NO;
				CODE_SIGN_IDENTITY = "";
				CURRENT_PROJECT_VERSION = 1;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = Sources/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MARKETING_VERSION = 1.6.0;
				PRODUCT_BUNDLE_IDENTIFIER = com.workbuddy.gateway;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SWIFT_EMIT_LOC_STRINGS = NO;
				SWIFT_VERSION = 5.0;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{CL_PROJ} /* Build configuration list for PBXProject "WorkBuddyGateway" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{CFG_PROJ_D} /* Debug */,
				{CFG_PROJ_R} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{CL_TARGET} /* Build configuration list for PBXNativeTarget "WorkBuddyGateway" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{CFG_TGT_D} /* Debug */,
				{CFG_TGT_R} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */
	}};
	rootObject = {PROJECT} /* Project object */;
}}
"""

SCHEME = """<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1500" version="1.7">
   <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference
               BuildableIdentifier="primary"
               BlueprintIdentifier="EE00000000000000000001"
               BuildableName="WorkBuddyGateway.app"
               BlueprintName="WorkBuddyGateway"
               ReferencedContainer="container:WorkBuddyGateway.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference
            BuildableIdentifier="primary"
            BlueprintIdentifier="EE00000000000000000001"
            BuildableName="WorkBuddyGateway.app"
            BlueprintName="WorkBuddyGateway"
            ReferencedContainer="container:WorkBuddyGateway.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference
            BuildableIdentifier="primary"
            BlueprintIdentifier="EE00000000000000000001"
            BuildableName="WorkBuddyGateway.app"
            BlueprintName="WorkBuddyGateway"
            ReferencedContainer="container:WorkBuddyGateway.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration="Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES">
   </ArchiveAction>
</Scheme>
"""

os.makedirs(os.path.join(PROJ, "xcshareddata", "xcschemes"), exist_ok=True)
with open(os.path.join(PROJ, "project.pbxproj"), "w", encoding="utf-8", newline="\n") as f:
    f.write(pbx)
with open(os.path.join(PROJ, "xcshareddata", "xcschemes", "WorkBuddyGateway.xcscheme"), "w", encoding="utf-8", newline="\n") as f:
    f.write(SCHEME)

print("swift files :", len(SWIFT_FILES))
print("pbxproj size:", len(pbx.encode("utf-8")), "bytes")
