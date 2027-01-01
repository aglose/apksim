// The types that iOS declares and apps ask for, and those of the app's Info.plist.
#import <MobileCoreServices/MobileCoreServices.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "Foundation_Private.h"

NSString *const UTTagClassFilenameExtension = @"public.filename-extension",
               *const UTTagClassMIMEType = @"public.mime-type";
const CFStringRef kUTTagClassFilenameExtension = CFSTR("public.filename-extension"),
                  kUTTagClassMIMEType = CFSTR("public.mime-type");
const CFStringRef kUTTypeItem = CFSTR("public.item");
const CFStringRef kUTTypeContent = CFSTR("public.content");
const CFStringRef kUTTypeCompositeContent = CFSTR("public.composite-content");
const CFStringRef kUTTypeData = CFSTR("public.data");
const CFStringRef kUTTypeDirectory = CFSTR("public.directory");
const CFStringRef kUTTypeFolder = CFSTR("public.folder");
const CFStringRef kUTTypeVolume = CFSTR("public.volume");
const CFStringRef kUTTypeSymLink = CFSTR("public.symlink");
const CFStringRef kUTTypeResolvable = CFSTR("com.apple.resolvable");
const CFStringRef kUTTypePackage = CFSTR("com.apple.package");
const CFStringRef kUTTypeBundle = CFSTR("com.apple.bundle");
const CFStringRef kUTTypeApplication = CFSTR("com.apple.application");
const CFStringRef kUTTypeApplicationBundle = CFSTR("com.apple.application-bundle");
const CFStringRef kUTTypeFramework = CFSTR("com.apple.framework");
const CFStringRef kUTTypeExecutable = CFSTR("public.executable");
const CFStringRef kUTTypeContact = CFSTR("public.contact");
const CFStringRef kUTTypeMessage = CFSTR("public.message");
const CFStringRef kUTTypeArchive = CFSTR("public.archive");
const CFStringRef kUTTypeText = CFSTR("public.text");
const CFStringRef kUTTypePlainText = CFSTR("public.plain-text");
const CFStringRef kUTTypeUTF8PlainText = CFSTR("public.utf8-plain-text");
const CFStringRef kUTTypeUTF16PlainText = CFSTR("public.utf16-plain-text");
const CFStringRef kUTTypeUTF16ExternalPlainText = CFSTR("public.utf16-external-plain-text");
const CFStringRef kUTTypeUTF8TabSeparatedText = CFSTR("public.utf8-tab-separated-values-text");
const CFStringRef kUTTypeDelimitedText = CFSTR("public.delimited-values-text");
const CFStringRef kUTTypeCommaSeparatedText = CFSTR("public.comma-separated-values-text");
const CFStringRef kUTTypeTabSeparatedText = CFSTR("public.tab-separated-values-text");
const CFStringRef kUTTypeRTF = CFSTR("public.rtf");
const CFStringRef kUTTypeRTFD = CFSTR("com.apple.rtfd");
const CFStringRef kUTTypeFlatRTFD = CFSTR("com.apple.flat-rtfd");
const CFStringRef kUTTypeHTML = CFSTR("public.html");
const CFStringRef kUTTypeXML = CFSTR("public.xml");
const CFStringRef kUTTypeSourceCode = CFSTR("public.source-code");
const CFStringRef kUTTypeScript = CFSTR("public.script");
const CFStringRef kUTTypeShellScript = CFSTR("public.shell-script");
const CFStringRef kUTTypePythonScript = CFSTR("public.python-script");
const CFStringRef kUTTypeSwiftSource = CFSTR("public.swift-source");
const CFStringRef kUTTypeCSource = CFSTR("public.c-source");
const CFStringRef kUTTypeObjectiveCSource = CFSTR("public.objective-c-source");
const CFStringRef kUTTypeCHeader = CFSTR("public.c-header");
const CFStringRef kUTTypeJavaScript = CFSTR("com.netscape.javascript-source");
const CFStringRef kUTTypeJSON = CFSTR("public.json");
const CFStringRef kUTTypePropertyList = CFSTR("com.apple.property-list");
const CFStringRef kUTTypeXMLPropertyList = CFSTR("com.apple.xml-property-list");
const CFStringRef kUTTypeBinaryPropertyList = CFSTR("com.apple.binary-property-list");
const CFStringRef kUTTypePDF = CFSTR("com.adobe.pdf");
const CFStringRef kUTTypeURL = CFSTR("public.url");
const CFStringRef kUTTypeFileURL = CFSTR("public.file-url");
const CFStringRef kUTTypeVCard = CFSTR("public.vcard");
const CFStringRef kUTTypeEmailMessage = CFSTR("public.email-message");
const CFStringRef kUTTypeCalendarEvent = CFSTR("public.calendar-event");
const CFStringRef kUTTypeToDoItem = CFSTR("public.to-do-item");
const CFStringRef kUTTypeImage = CFSTR("public.image");
const CFStringRef kUTTypeJPEG = CFSTR("public.jpeg");
const CFStringRef kUTTypePNG = CFSTR("public.png");
const CFStringRef kUTTypeGIF = CFSTR("com.compuserve.gif");
const CFStringRef kUTTypeTIFF = CFSTR("public.tiff");
const CFStringRef kUTTypeBMP = CFSTR("com.microsoft.bmp");
const CFStringRef kUTTypeICO = CFSTR("com.microsoft.ico");
const CFStringRef kUTTypeAppleICNS = CFSTR("com.apple.icns");
const CFStringRef kUTTypeScalableVectorGraphics = CFSTR("public.svg-image");
const CFStringRef kUTTypeRawImage = CFSTR("public.camera-raw-image");
const CFStringRef kUTTypeLivePhoto = CFSTR("com.apple.live-photo");
const CFStringRef kUTTypeAudiovisualContent = CFSTR("public.audiovisual-content");
const CFStringRef kUTTypeMovie = CFSTR("public.movie");
const CFStringRef kUTTypeVideo = CFSTR("public.video");
const CFStringRef kUTTypeQuickTimeMovie = CFSTR("com.apple.quicktime-movie");
const CFStringRef kUTTypeMPEG = CFSTR("public.mpeg");
const CFStringRef kUTTypeMPEG2Video = CFSTR("public.mpeg-2-video");
const CFStringRef kUTTypeMPEG2TransportStream = CFSTR("public.mpeg-2-transport-stream");
const CFStringRef kUTTypeMPEG4 = CFSTR("public.mpeg-4");
const CFStringRef kUTTypeAVIMovie = CFSTR("public.avi");
const CFStringRef kUTTypeAudio = CFSTR("public.audio");
const CFStringRef kUTTypeMP3 = CFSTR("public.mp3");
const CFStringRef kUTTypeMPEG4Audio = CFSTR("public.mpeg-4-audio");
const CFStringRef kUTTypeAppleProtectedMPEG4Audio = CFSTR("com.apple.protected-mpeg-4-audio");
const CFStringRef kUTTypeWaveformAudio = CFSTR("com.microsoft.waveform-audio");
const CFStringRef kUTTypeAudioInterchangeFileFormat = CFSTR("public.aiff-audio");
const CFStringRef kUTTypeMIDIAudio = CFSTR("public.midi-audio");
const CFStringRef kUTTypePlaylist = CFSTR("public.playlist");
const CFStringRef kUTTypeM3UPlaylist = CFSTR("public.m3u-playlist");
const CFStringRef kUTTypeZipArchive = CFSTR("public.zip-archive");
const CFStringRef kUTTypeGNUZipArchive = CFSTR("org.gnu.gnu-zip-archive");
const CFStringRef kUTTypeBzip2Archive = CFSTR("public.bzip2-archive");
const CFStringRef kUTTypeElectronicPublication = CFSTR("org.idpf.epub-container");
const CFStringRef kUTTypeSpreadsheet = CFSTR("public.spreadsheet");
const CFStringRef kUTTypePresentation = CFSTR("public.presentation");
const CFStringRef kUTTypeDatabase = CFSTR("public.database");
const CFStringRef kUTTypeFont = CFSTR("public.font");
const CFStringRef kUTTypeBookmark = CFSTR("public.bookmark");
const CFStringRef kUTTypeInternetLocation = CFSTR("com.apple.internet-location");
const CFStringRef kUTTypeLog = CFSTR("public.log");
const CFStringRef kUTType3DContent = CFSTR("public.3d-content");
const CFStringRef kUTTypeDiskImage = CFSTR("com.apple.disk-image");
const CFStringRef kUTTypeAliasFile = CFSTR("com.apple.alias-file");
const CFStringRef kUTTypeMountPoint = CFSTR("com.apple.mount-point");
const CFStringRef kUTTypeURLBookmarkData = CFSTR("com.apple.bookmark");
const CFStringRef kUTTypeCPlusPlusSource = CFSTR("public.c-plus-plus-source");
const CFStringRef kUTTypeObjectiveCPlusPlusSource = CFSTR("public.objective-c-plus-plus-source");
const CFStringRef kUTTypeCPlusPlusHeader = CFSTR("public.c-plus-plus-header");
const CFStringRef kUTTypeAssemblyLanguageSource = CFSTR("public.assembly-source");
const CFStringRef kUTTypePerlScript = CFSTR("public.perl-script");
const CFStringRef kUTTypeRubyScript = CFSTR("public.ruby-script");
const CFStringRef kUTTypePHPScript = CFSTR("public.php-script");
const CFStringRef kUTTypeAppleScript = CFSTR("com.apple.applescript.text");
const CFStringRef kUTTypeOSAScript = CFSTR("com.apple.applescript.script");
const CFStringRef kUTTypeOSAScriptBundle = CFSTR("com.apple.applescript.script-bundle");
const CFStringRef kUTTypeWebArchive = CFSTR("com.apple.webarchive");
const CFStringRef kUTTypeAppleProtectedMPEG4Video = CFSTR("com.apple.protected-mpeg-4-video");
const CFStringRef kUTTypePKCS12 = CFSTR("com.rsa.pkcs-12");
const CFStringRef kUTTypeX509Certificate = CFSTR("public.x509-certificate");
const CFStringRef kUTTypePluginBundle = CFSTR("com.apple.plugin");
const CFStringRef kUTTypeSpotlightImporter = CFSTR("com.apple.metadata-importer");
const CFStringRef kUTTypeQuickLookGenerator = CFSTR("com.apple.quicklook-generator");
const CFStringRef kUTTypeXPCService = CFSTR("com.apple.xpc-service");
const CFStringRef kUTTypeUnixExecutable = CFSTR("public.unix-executable");
const CFStringRef kUTTypeSystemPreferencesPane = CFSTR("com.apple.systempreference.prefpane");
const CFStringRef kUTTypeWindowsExecutable = CFSTR("com.microsoft.windows-executable");
const CFStringRef kUTTypeJavaSource = CFSTR("com.sun.java-source");
const CFStringRef kUTTypeJavaClass = CFSTR("com.sun.java-class");
const CFStringRef kUTTypeJavaArchive = CFSTR("com.sun.java-archive");
const CFStringRef kUTTypeJPEG2000 = CFSTR("public.jpeg-2000");
const CFStringRef kUTTypeQuickTimeImage = CFSTR("com.apple.quicktime-image");
const CFStringRef kUTTypeAliasRecord = CFSTR("com.apple.alias-record");
const CFStringRef kUTTypeTXNTextAndMultimediaData = CFSTR("com.apple.txn.text-multimedia-data");

// identifier, file name extensions, MIME types, what it conforms to, description, constant
#define TYPES(T) \
  T("public.item", "", "", "", "item", UTTypeItem) \
  T("public.content", "", "", "", "content", UTTypeContent) \
  T("public.composite-content", "", "", "public.content", "composite content", UTTypeCompositeContent) \
  T("public.data", "", "", "public.item", "data", UTTypeData) \
  T("public.directory", "", "", "public.item", "directory", UTTypeDirectory) \
  T("public.folder", "", "", "public.directory", "folder", UTTypeFolder) \
  T("public.volume", "", "", "public.folder", "volume", UTTypeVolume) \
  T("public.symlink", "", "", "public.item", "symbolic link", UTTypeSymbolicLink) \
  T("com.apple.resolvable", "", "", "public.item", "resolvable", UTTypeResolvable) \
  T("com.apple.package", "", "", "public.directory", "package", UTTypePackage) \
  T("com.apple.bundle", "", "", "public.directory", "bundle", UTTypeBundle) \
  T("com.apple.application", "", "", "public.executable", "application", UTTypeApplication) \
  T("com.apple.application-bundle", "app", "", "com.apple.application,com.apple.bundle,com.apple.package", \
    "application", UTTypeApplicationBundle) \
  T("com.apple.framework", "framework", "", "com.apple.bundle", "framework", UTTypeFramework) \
  T("public.executable", "", "", "public.item", "executable", UTTypeExecutable) \
  T("public.contact", "", "", "public.item", "contact", UTTypeContact) \
  T("public.message", "", "", "public.item", "message", UTTypeMessage) \
  T("public.archive", "", "", "public.item", "archive", UTTypeArchive) \
  T("public.text", "", "", "public.data,public.content", "text", UTTypeText) \
  T("public.plain-text", "txt,text", "text/plain", "public.text", "text", UTTypePlainText) \
  T("public.utf8-plain-text", "", "", "public.plain-text", "Unicode text", UTTypeUTF8PlainText) \
  T("public.utf16-plain-text", "", "", "public.plain-text", "Unicode text", UTTypeUTF16PlainText) \
  T("public.utf16-external-plain-text", "", "", "public.plain-text", "Unicode text", UTTypeUTF16ExternalPlainText) \
  T("public.utf8-tab-separated-values-text", "tsv", "text/tab-separated-values", \
    "public.delimited-values-text,public.utf8-plain-text", "tab-separated values", UTTypeUTF8TabSeparatedText) \
  T("public.delimited-values-text", "", "", "public.text", "delimited text", UTTypeDelimitedText) \
  T("public.comma-separated-values-text", "csv", "text/csv", "public.delimited-values-text", "CSV document", \
    UTTypeCommaSeparatedText) \
  T("public.tab-separated-values-text", "", "", "public.delimited-values-text", "TSV document", \
    UTTypeTabSeparatedText) \
  T("public.rtf", "rtf", "text/rtf,application/rtf", "public.text", "RTF document", UTTypeRTF) \
  T("com.apple.rtfd", "rtfd", "", "public.composite-content,com.apple.package", "RTFD document", UTTypeRTFD) \
  T("com.apple.flat-rtfd", "", "", "public.data,public.composite-content", "flat RTFD document", UTTypeFlatRTFD) \
  T("public.html", "html,htm,shtml,shtm", "text/html", "public.text", "HTML text", UTTypeHTML) \
  T("public.xml", "xml", "application/xml,text/xml", "public.text", "XML text", UTTypeXML) \
  T("public.yaml", "yml,yaml", "application/x-yaml", "public.text", "YAML document", UTTypeYAML) \
  T("public.css", "css", "text/css", "public.text", "CSS", UTTypeCSS) \
  T("net.daringfireball.markdown", "md,markdown", "text/markdown", "public.plain-text", "Markdown text", _) \
  T("public.source-code", "", "", "public.plain-text", "source code", UTTypeSourceCode) \
  T("public.script", "", "", "public.source-code", "script", UTTypeScript) \
  T("public.shell-script", "sh,command", "", "public.script", "shell script", UTTypeShellScript) \
  T("public.python-script", "py", "text/x-python-script", "public.script", "Python script", UTTypePythonScript) \
  T("public.swift-source", "swift", "", "public.source-code", "Swift source code", UTTypeSwiftSource) \
  T("public.c-source", "c", "", "public.source-code", "C source code", UTTypeCSource) \
  T("public.objective-c-source", "m", "", "public.source-code", "Objective-C source code", UTTypeObjectiveCSource) \
  T("public.c-header", "h", "", "public.source-code", "C header", UTTypeCHeader) \
  T("com.netscape.javascript-source", "js,javascript,jscript", "text/javascript,application/javascript", \
    "public.source-code,public.executable", "JavaScript", UTTypeJavaScript) \
  T("public.json", "json", "application/json", "public.text", "JSON", UTTypeJSON) \
  T("com.apple.property-list", "plist", "", "public.data", "property list", UTTypePropertyList) \
  T("com.apple.xml-property-list", "", "", "public.xml,com.apple.property-list", "XML property list", \
    UTTypeXMLPropertyList) \
  T("com.apple.binary-property-list", "", "", "com.apple.property-list", "binary property list", \
    UTTypeBinaryPropertyList) \
  T("com.adobe.pdf", "pdf", "application/pdf", "public.data,public.composite-content", "PDF document", UTTypePDF) \
  T("public.x509-certificate", "cer,crt,der", "application/x-x509-ca-cert", "public.data", "certificate", UTTypeX509Certificate) \
  T("public.url", "", "", "public.data", "URL", UTTypeURL) \
  T("public.file-url", "", "", "public.url", "file URL", UTTypeFileURL) \
  T("public.vcard", "vcf,vcard", "text/directory,text/vcard,text/x-vcard", "public.text,public.contact", "vCard", \
    UTTypeVCard) \
  T("public.email-message", "", "", "public.message", "email message", UTTypeEmailMessage) \
  T("public.calendar-event", "", "", "public.item", "calendar event", UTTypeCalendarEvent) \
  T("public.to-do-item", "", "", "public.calendar-event", "to-do item", UTTypeToDoItem) \
  T("com.apple.ical.ics", "ics", "text/calendar", "public.text,public.calendar-event", "calendar", _) \
  T("public.image", "", "", "public.data,public.content", "image", UTTypeImage) \
  T("public.jpeg", "jpeg,jpg,jpe", "image/jpeg", "public.image", "JPEG image", UTTypeJPEG) \
  T("public.png", "png", "image/png", "public.image", "PNG image", UTTypePNG) \
  T("com.compuserve.gif", "gif", "image/gif", "public.image", "GIF image", UTTypeGIF) \
  T("public.tiff", "tiff,tif", "image/tiff", "public.image", "TIFF image", UTTypeTIFF) \
  T("public.heic", "heic", "image/heic", "public.heif-standard", "HEIC image", UTTypeHEIC) \
  T("public.heif", "heif", "image/heif", "public.heif-standard", "HEIF image", UTTypeHEIF) \
  T("public.heif-standard", "", "", "public.image", "HEIF standard", _) \
  T("org.webmproject.webp", "webp", "image/webp", "public.image", "WebP image", UTTypeWebP) \
  T("com.microsoft.bmp", "bmp,dib", "image/bmp", "public.image", "BMP image", UTTypeBMP) \
  T("com.microsoft.ico", "ico", "image/vnd.microsoft.icon", "public.image", "Windows icon image", UTTypeICO) \
  T("com.apple.icns", "icns", "", "public.image", "Apple icon image", UTTypeICNS) \
  T("public.svg-image", "svg,svgz", "image/svg+xml", "public.image,public.xml", "SVG document", UTTypeSVG) \
  T("public.camera-raw-image", "", "", "public.image", "RAW image", UTTypeRAWImage) \
  T("com.apple.live-photo", "", "", "public.item", "Live Photo", UTTypeLivePhoto) \
  T("public.audiovisual-content", "", "", "public.data,public.content", "audiovisual content", \
    UTTypeAudiovisualContent) \
  T("public.movie", "", "", "public.audiovisual-content", "movie", UTTypeMovie) \
  T("public.video", "", "", "public.movie", "video", UTTypeVideo) \
  T("com.apple.quicktime-movie", "mov,qt", "video/quicktime", "public.movie", "QuickTime movie", UTTypeQuickTimeMovie) \
  T("public.mpeg", "mpg,mpeg,mpe,m75,m15", "video/mpeg", "public.movie", "MPEG movie", UTTypeMPEG) \
  T("public.mpeg-2-video", "m2v", "video/mpeg2", "public.video", "MPEG-2 video", UTTypeMPEG2Video) \
  T("public.mpeg-2-transport-stream", "ts", "", "public.movie", "MPEG-2 transport stream", UTTypeMPEG2TransportStream) \
  T("public.mpeg-4", "mp4,mpg4", "video/mp4", "public.movie", "MPEG-4 movie", UTTypeMPEG4Movie) \
  T("com.apple.m4v-video", "m4v", "video/x-m4v", "public.movie", "MPEG-4 movie", _) \
  T("public.avi", "avi,vfw", "video/avi", "public.movie", "AVI movie", UTTypeAVI) \
  T("public.audio", "", "", "public.audiovisual-content", "audio", UTTypeAudio) \
  T("public.mp3", "mp3", "audio/mpeg", "public.audio", "MP3 audio", UTTypeMP3) \
  T("public.mpeg-4-audio", "mp4a", "audio/mp4", "public.mpeg-4,public.audio", "MPEG-4 audio", UTTypeMPEG4Audio) \
  T("com.apple.m4a-audio", "m4a", "audio/x-m4a", "public.audio", "Apple MPEG-4 audio", _) \
  T("com.apple.protected-mpeg-4-audio", "m4p", "", "public.audio", "protected MPEG-4 audio", \
    UTTypeAppleProtectedMPEG4Audio) \
  T("com.microsoft.waveform-audio", "wav,wave,bwf", "audio/vnd.wave,audio/wav", "public.audio", "Waveform audio", \
    UTTypeWAV) \
  T("public.aiff-audio", "aiff,aif", "audio/aiff", "public.aifc-audio", "AIFF audio", UTTypeAIFF) \
  T("public.aifc-audio", "aifc", "", "public.audio", "AIFF-C audio", _) \
  T("com.apple.coreaudio-format", "caf", "", "public.audio", "CoreAudio format", _) \
  T("public.midi-audio", "midi,mid", "audio/midi", "public.audio", "MIDI audio", UTTypeMIDI) \
  T("public.playlist", "", "", "public.text", "playlist", UTTypePlaylist) \
  T("public.m3u-playlist", "m3u,m3u8", "audio/mpegurl", "public.playlist", "M3U playlist", UTTypeM3UPlaylist) \
  T("public.zip-archive", "zip", "application/zip", "public.data,public.archive", "ZIP archive", UTTypeZIP) \
  T("org.gnu.gnu-zip-archive", "gz,gzip", "application/x-gzip", "public.data,public.archive", \
    "gzip compressed archive", UTTypeGZIP) \
  T("public.bzip2-archive", "bz2,bzip2", "application/x-bzip2", "public.data,public.archive", \
    "bzip2 compressed archive", UTTypeBZ2) \
  T("public.tar-archive", "tar", "application/x-tar", "public.data,public.archive", "tar archive", _) \
  T("org.idpf.epub-container", "epub", "application/epub+zip", "public.data,public.composite-content", \
    "EPUB document", UTTypeEPUB) \
  T("com.microsoft.word.doc", "doc", "application/msword", "public.data,public.composite-content", \
    "Microsoft Word document", _) \
  T("org.openxmlformats.wordprocessingml.document", "docx", \
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document", "public.data,public.composite-content", \
    "Office Open XML word processing document", _) \
  T("com.microsoft.excel.xls", "xls", "application/vnd.ms-excel", "public.data,public.spreadsheet", \
    "Microsoft Excel spreadsheet", _) \
  T("org.openxmlformats.spreadsheetml.sheet", "xlsx", \
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "public.data,public.spreadsheet", \
    "Office Open XML spreadsheet", _) \
  T("com.microsoft.powerpoint.ppt", "ppt", "application/vnd.ms-powerpoint", "public.data,public.presentation", \
    "Microsoft PowerPoint presentation", _) \
  T("org.openxmlformats.presentationml.presentation", "pptx", \
    "application/vnd.openxmlformats-officedocument.presentationml.presentation", "public.data,public.presentation", \
    "Office Open XML presentation", _) \
  T("public.spreadsheet", "", "", "public.composite-content", "spreadsheet", UTTypeSpreadsheet) \
  T("public.presentation", "", "", "public.composite-content", "presentation", UTTypePresentation) \
  T("public.database", "", "", "public.data", "database", UTTypeDatabase) \
  T("public.font", "", "", "public.data", "font", UTTypeFont) \
  T("public.truetype-ttf-font", "ttf", "font/ttf", "public.font", "TrueType font", _) \
  T("public.opentype-font", "otf", "font/otf", "public.font", "OpenType font", _) \
  T("public.bookmark", "", "", "public.data", "bookmark", UTTypeBookmark) \
  T("com.apple.internet-location", "", "", "public.data", "internet location", UTTypeInternetLocation) \
  T("public.log", "log", "", "public.plain-text", "log", UTTypeLog) \
  T("public.3d-content", "", "", "public.content", "3D content", UTType3DContent) \
  T("com.pixar.universal-scene-description-mobile", "usdz", "model/vnd.usdz+zip", "public.data,public.3d-content", \
    "USDZ package", UTTypeUSDZ) \
  T("com.apple.alias-file", "", "", "public.data,com.apple.resolvable", "alias", UTTypeAliasFile) \
  T("com.apple.mount-point", "", "", "com.apple.resolvable", "mount point", UTTypeMountPoint) \
  T("com.apple.bookmark", "", "", "public.data,com.apple.resolvable", "bookmark data", UTTypeURLBookmarkData) \
  T("public.c-plus-plus-source", "cpp,cp,cc,cxx,c++", "", "public.source-code", "C++ source code", \
    UTTypeCPlusPlusSource) \
  T("public.objective-c-plus-plus-source", "mm", "", "public.source-code", "Objective-C++ source code", \
    UTTypeObjectiveCPlusPlusSource) \
  T("public.c-plus-plus-header", "hpp,hh,hxx,h++", "", "public.source-code", "C++ header", UTTypeCPlusPlusHeader) \
  T("public.assembly-source", "s", "", "public.source-code", "assembly source code", UTTypeAssemblyLanguageSource) \
  T("public.make-source", "mk,mak", "", "public.script", "Makefile", UTTypeMakefile) \
  T("public.perl-script", "pl,pm", "text/x-perl-script", "public.shell-script", "Perl script", UTTypePerlScript) \
  T("public.ruby-script", "rb,rbw", "text/x-ruby-script", "public.shell-script", "Ruby script", UTTypeRubyScript) \
  T("public.php-script", "php,php3,php4,phtml", "text/php,text/x-php-script,application/php", \
    "public.shell-script", "PHP script", UTTypePHPScript) \
  T("com.apple.applescript.text", "applescript", "", "public.script", "AppleScript text", UTTypeAppleScript) \
  T("com.apple.applescript.script", "scpt", "", "public.data,public.script", "AppleScript script", UTTypeOSAScript) \
  T("com.apple.applescript.script-bundle", "scptd", "", \
    "com.apple.bundle,com.apple.package,public.script", "AppleScript bundle", UTTypeOSAScriptBundle) \
  T("com.apple.webarchive", "webarchive", "application/x-webarchive", \
    "public.data,public.composite-content", "web archive", UTTypeWebArchive) \
  T("com.pixar.universal-scene-description", "usd,usda,usdc", "", "public.data,public.3d-content", "USD file", \
    UTTypeUSD) \
  T("com.apple.reality", "reality", "", "public.data", "Reality file", UTTypeRealityFile) \
  T("com.apple.scenekit.scene", "scn", "", "public.data,public.3d-content", "SceneKit scene", UTTypeSceneKitScene) \
  T("com.apple.arobject", "arobject", "", "public.data", "AR reference object", UTTypeARReferenceObject) \
  T("com.apple.haptics.ahap", "ahap", "", "public.data", "haptic pattern", UTTypeAHAP) \
  T("com.apple.protected-mpeg-4-video", "", "", "public.movie", "protected MPEG-4 video", \
    UTTypeAppleProtectedMPEG4Video) \
  T("com.apple.archive", "aar", "", "public.data,public.archive", "Apple Archive", UTTypeAppleArchive) \
  T("com.microsoft.internet-shortcut", "url", "", "public.data,com.apple.internet-location", "internet shortcut", \
    UTTypeInternetShortcut) \
  T("com.rsa.pkcs-12", "p12,pfx", "application/x-pkcs12", "public.data", "PKCS #12 data", UTTypePKCS12) \
  T("public.x509-certificate", "cer,crt,der", "application/x-x509-ca-cert,application/pkix-cert", \
    "public.data", "X.509 certificate", UTTypeX509Certificate) \
  T("com.apple.plugin", "plugin", "", "com.apple.bundle,com.apple.package", "plug-in", UTTypePluginBundle) \
  T("com.apple.metadata-importer", "mdimporter", "", "com.apple.bundle", "Spotlight importer", \
    UTTypeSpotlightImporter) \
  T("com.apple.quicklook-generator", "qlgenerator", "", "com.apple.bundle", "Quick Look generator", \
    UTTypeQuickLookGenerator) \
  T("com.apple.xpc-service", "xpc", "", "com.apple.bundle,com.apple.package", "XPC service", UTTypeXPCService) \
  T("com.apple.application-and-system-extension", "appex", "", "com.apple.xpc-service", "application extension", \
    UTTypeApplicationExtension) \
  T("public.unix-executable", "", "", "public.data,public.executable", "Unix executable", UTTypeUnixExecutable) \
  T("com.microsoft.windows-executable", "exe", "application/x-msdownload", \
    "public.data,public.executable", "Windows executable", UTTypeEXE) \
  T("com.apple.systempreference.prefpane", "prefPane", "", "com.apple.bundle,com.apple.package", "preference pane", \
    UTTypeSystemPreferencesPane) \
  T("com.apple.disk-image", "dmg", "application/x-apple-diskimage", "public.data,public.archive", "disk image", \
    UTTypeDiskImage)

// The constants point to objects made at load time, so here they are variables, under other names.
#define VARIABLE(name) UTType *apx_##name __asm__("_" #name);
VARIABLE(UTTypeItem) VARIABLE(UTTypeContent) VARIABLE(UTTypeCompositeContent) VARIABLE(UTTypeData)
VARIABLE(UTTypeDirectory) VARIABLE(UTTypeFolder) VARIABLE(UTTypeVolume) VARIABLE(UTTypeSymbolicLink)
VARIABLE(UTTypeResolvable) VARIABLE(UTTypePackage) VARIABLE(UTTypeBundle) VARIABLE(UTTypeApplication)
VARIABLE(UTTypeApplicationBundle) VARIABLE(UTTypeFramework) VARIABLE(UTTypeExecutable) VARIABLE(UTTypeContact)
VARIABLE(UTTypeMessage) VARIABLE(UTTypeArchive) VARIABLE(UTTypeText) VARIABLE(UTTypePlainText)
VARIABLE(UTTypeUTF8PlainText) VARIABLE(UTTypeUTF16PlainText) VARIABLE(UTTypeUTF16ExternalPlainText)
VARIABLE(UTTypeUTF8TabSeparatedText) VARIABLE(UTTypeDelimitedText) VARIABLE(UTTypeCommaSeparatedText)
VARIABLE(UTTypeTabSeparatedText) VARIABLE(UTTypeRTF) VARIABLE(UTTypeRTFD) VARIABLE(UTTypeFlatRTFD)
VARIABLE(UTTypeHTML) VARIABLE(UTTypeXML) VARIABLE(UTTypeYAML) VARIABLE(UTTypeCSS) VARIABLE(UTTypeSourceCode)
VARIABLE(UTTypeScript) VARIABLE(UTTypeShellScript) VARIABLE(UTTypePythonScript) VARIABLE(UTTypeSwiftSource)
VARIABLE(UTTypeCSource) VARIABLE(UTTypeObjectiveCSource) VARIABLE(UTTypeCHeader) VARIABLE(UTTypeJavaScript)
VARIABLE(UTTypeJSON) VARIABLE(UTTypePropertyList) VARIABLE(UTTypeXMLPropertyList) VARIABLE(UTTypeBinaryPropertyList)
VARIABLE(UTTypePDF) VARIABLE(UTTypeX509Certificate) VARIABLE(UTTypeURL) VARIABLE(UTTypeFileURL) VARIABLE(UTTypeVCard) VARIABLE(UTTypeEmailMessage)
VARIABLE(UTTypeCalendarEvent) VARIABLE(UTTypeToDoItem) VARIABLE(UTTypeImage) VARIABLE(UTTypeJPEG) VARIABLE(UTTypePNG)
VARIABLE(UTTypeGIF) VARIABLE(UTTypeTIFF) VARIABLE(UTTypeHEIC) VARIABLE(UTTypeHEIF) VARIABLE(UTTypeWebP)
VARIABLE(UTTypeBMP) VARIABLE(UTTypeICO) VARIABLE(UTTypeICNS) VARIABLE(UTTypeSVG) VARIABLE(UTTypeRAWImage)
VARIABLE(UTTypeLivePhoto) VARIABLE(UTTypeAudiovisualContent) VARIABLE(UTTypeMovie) VARIABLE(UTTypeVideo)
VARIABLE(UTTypeQuickTimeMovie) VARIABLE(UTTypeMPEG) VARIABLE(UTTypeMPEG2Video) VARIABLE(UTTypeMPEG2TransportStream)
VARIABLE(UTTypeMPEG4Movie) VARIABLE(UTTypeAVI) VARIABLE(UTTypeAudio) VARIABLE(UTTypeMP3) VARIABLE(UTTypeMPEG4Audio)
VARIABLE(UTTypeAppleProtectedMPEG4Audio) VARIABLE(UTTypeWAV) VARIABLE(UTTypeAIFF) VARIABLE(UTTypeMIDI)
VARIABLE(UTTypePlaylist) VARIABLE(UTTypeM3UPlaylist) VARIABLE(UTTypeZIP) VARIABLE(UTTypeGZIP) VARIABLE(UTTypeBZ2)
VARIABLE(UTTypeEPUB) VARIABLE(UTTypeSpreadsheet) VARIABLE(UTTypePresentation) VARIABLE(UTTypeDatabase)
VARIABLE(UTTypeFont) VARIABLE(UTTypeBookmark) VARIABLE(UTTypeInternetLocation) VARIABLE(UTTypeLog)
VARIABLE(UTType3DContent) VARIABLE(UTTypeUSDZ) VARIABLE(UTTypeDiskImage)
VARIABLE(UTTypeAliasFile) VARIABLE(UTTypeMountPoint) VARIABLE(UTTypeURLBookmarkData) VARIABLE(UTTypeCPlusPlusSource)
VARIABLE(UTTypeObjectiveCPlusPlusSource) VARIABLE(UTTypeCPlusPlusHeader) VARIABLE(UTTypeAssemblyLanguageSource)
VARIABLE(UTTypeMakefile) VARIABLE(UTTypePerlScript) VARIABLE(UTTypeRubyScript) VARIABLE(UTTypePHPScript)
VARIABLE(UTTypeAppleScript) VARIABLE(UTTypeOSAScript) VARIABLE(UTTypeOSAScriptBundle) VARIABLE(UTTypeWebArchive)
VARIABLE(UTTypeUSD) VARIABLE(UTTypeRealityFile) VARIABLE(UTTypeSceneKitScene) VARIABLE(UTTypeARReferenceObject)
VARIABLE(UTTypeAHAP) VARIABLE(UTTypeAppleProtectedMPEG4Video) VARIABLE(UTTypeAppleArchive)
VARIABLE(UTTypeInternetShortcut) VARIABLE(UTTypePKCS12) VARIABLE(UTTypeX509Certificate) VARIABLE(UTTypePluginBundle)
VARIABLE(UTTypeSpotlightImporter) VARIABLE(UTTypeQuickLookGenerator) VARIABLE(UTTypeXPCService)
VARIABLE(UTTypeApplicationExtension) VARIABLE(UTTypeUnixExecutable) VARIABLE(UTTypeEXE)
VARIABLE(UTTypeSystemPreferencesPane)
typedef struct { const char *identifier, *extensions, *mimes, *parents, *text; __strong UTType **constant; } Row;
static UTType *apx__;  // for a row without a constant
static const Row rows[] = {
#define ROW(identifier, extensions, mimes, parents, text, name) \
  {identifier, extensions, mimes, parents, text, &apx_##name},
    TYPES(ROW)};

static NSArray<NSString *> *split(const char *s) { return *s ? [@(s) componentsSeparatedByString:@","] : @[]; }
static NSArray<NSString *> *strings(id v) {  // in an Info.plist one value stands without its array
  return [v isKindOfClass:[NSArray class]] ? v : v ? @[ v ] : @[];
}
// The identifier that iOS makes up for a tag that nothing declares: "dyn.a" and the tag in base 32.
static const char kDigits[] = "abcdefghkmnpqrstuvwxyz0123456789";
static NSString *encoded(NSString *tag, NSString *tagClass, UTType *parent) {
  NSString *p = !parent || [parent.identifier isEqual:@"public.data"] ? @"6" : parent.identifier;
  const char *text =
      [NSString stringWithFormat:@"?0=%@:%@=%@", p, [tagClass isEqual:UTTagClassMIMEType] ? @"3" : @"1", tag]
          .UTF8String;
  NSMutableString *out = [@"dyn.a" mutableCopy];
  unsigned bits = 0, n = 0;
  for (; *text || n; ) {
    if (n < 5) {
      bits = bits << 8 | (uint8_t)*text;
      if (*text) text++, n += 8;
      else bits = bits >> 8 << (5 - n), n = 5;
    }
    n -= 5;
    [out appendFormat:@"%c", kDigits[bits >> n & 31]];
  }
  return out;
}
static NSString *decoded(NSString *identifier) {
  NSMutableData *d = [NSMutableData data];
  unsigned bits = 0, n = 0;
  for (const char *c = identifier.UTF8String + 5; *c; c++) {
    const char *at = strchr(kDigits, *c);
    if (!at) return nil;
    bits = bits << 5 | (unsigned)(at - kDigits);
    n += 5;
    if (n < 8) continue;
    n -= 8;
    uint8_t b = bits >> n;
    [d appendBytes:&b length:1];
  }
  return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

static BOOL hasTag(NSArray<NSString *> *tags, NSString *tag) {  // an Info.plist may spell them with capitals
  for (NSString *one in tags)
    if ([one isKindOfClass:[NSString class]] && [one caseInsensitiveCompare:tag] == NSOrderedSame) return YES;
  return NO;
}

@implementation UTType {
  const Row *_row;      // or
  NSDictionary *_plist;  // from the app
  NSArray<NSString *> *_extensions, *_mimes, *_parents;
}
static NSMutableDictionary<NSString *, UTType *> *gTypes;
static NSMutableArray<UTType *> *gOrder;
static void add(UTType *t) {
  if (gTypes[t->_identifier]) return;
  gTypes[t->_identifier] = t;
  [gOrder addObject:t];
}
+ (void)load {
  gTypes = [NSMutableDictionary dictionary];
  gOrder = [NSMutableArray array];
  for (size_t i = 0; i < sizeof rows / sizeof *rows; i++) {
    UTType *t = [UTType new];
    t->_row = &rows[i];
    t->_identifier = @(rows[i].identifier);
    *rows[i].constant = t;
    add(t);
  }
}
static void declareAppTypes(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSBundle *app = [NSBundle mainBundle];
    for (NSString *key in @[ @"UTExportedTypeDeclarations", @"UTImportedTypeDeclarations" ])
      for (NSDictionary *d in [app objectForInfoDictionaryKey:key]) {
        if (![d[@"UTTypeIdentifier"] length]) continue;
        UTType *t = [UTType new];
        t->_plist = d;
        t->_identifier = d[@"UTTypeIdentifier"];
        add(t);
      }
  });
}
// Filled in when first asked for, by any thread: without the lock two of them would, and the second let the first one's
// array go while that is still in use.
- (NSArray *)_apxExtensions {
  @synchronized(self) {
    return _extensions
               ?: (_extensions = _row ? split(_row->extensions)
                                      : strings(_plist[@"UTTypeTagSpecification"][UTTagClassFilenameExtension]));
  }
}
- (NSArray *)_apxMimes {
  @synchronized(self) {
    return _mimes
               ?: (_mimes = _row ? split(_row->mimes) : strings(_plist[@"UTTypeTagSpecification"][UTTagClassMIMEType]));
  }
}
- (NSArray *)_apxParents {
  @synchronized(self) {
    return _parents ?: (_parents = _row ? split(_row->parents) : strings(_plist[@"UTTypeConformsTo"]));
  }
}
+ (instancetype)_apxUndeclared:(NSString *)identifier parent:(UTType *)parent {
  UTType *t = [self new];
  t->_identifier = [identifier copy];
  t->_parents = @[ parent.identifier ?: @"public.data" ];
  return t;
}
+ (instancetype)typeWithIdentifier:(NSString *)identifier {
  declareAppTypes();
  UTType *known = gTypes[identifier ?: @""];
  if (known || ![identifier hasPrefix:@"dyn.a"]) return known;
  NSArray *parts = [decoded(identifier) componentsSeparatedByString:@":"];
  if (parts.count < 2 || [parts[1] length] < 3 || ![parts[0] hasPrefix:@"?0="]) return nil;
  NSString *parent = [parts[0] substringFromIndex:3];
  UTType *t = [self _apxUndeclared:identifier parent:gTypes[parent]];
  if ([parts[1] hasPrefix:@"3="]) t->_mimes = @[ [parts[1] substringFromIndex:2] ];
  else t->_extensions = @[ [parts[1] substringFromIndex:2] ];
  return t;
}
+ (NSArray<UTType *> *)typesWithTag:(NSString *)tag tagClass:(NSString *)tagClass conformingToType:(UTType *)supertype {
  declareAppTypes();
  BOOL mime = [tagClass isEqual:UTTagClassMIMEType];
  if (!tag.length) return @[];
  NSMutableArray *found = [NSMutableArray array];
  for (UTType *t in gOrder)
    if (hasTag(mime ? t._apxMimes : t._apxExtensions, tag) && (!supertype || [t conformsToType:supertype]))
      [found addObject:t];
  if (found.count) return found;
  tag = tag.lowercaseString;
  UTType *made = [self _apxUndeclared:encoded(tag, tagClass, supertype) parent:supertype];
  if (mime) made->_mimes = @[ tag ];
  else made->_extensions = @[ tag ];
  return @[ made ];
}
+ (instancetype)typeWithTag:(NSString *)tag tagClass:(NSString *)tagClass conformingToType:(UTType *)supertype {
  return [self typesWithTag:tag tagClass:tagClass conformingToType:supertype].firstObject;
}
+ (instancetype)typeWithFilenameExtension:(NSString *)e {
  return [self typeWithTag:e tagClass:UTTagClassFilenameExtension conformingToType:apx_UTTypeData];
}
+ (instancetype)typeWithFilenameExtension:(NSString *)e conformingToType:(UTType *)type {
  return [self typeWithTag:e tagClass:UTTagClassFilenameExtension conformingToType:type];
}
+ (instancetype)typeWithMIMEType:(NSString *)m {
  return [self typeWithTag:m tagClass:UTTagClassMIMEType conformingToType:apx_UTTypeData];
}
+ (instancetype)typeWithMIMEType:(NSString *)m conformingToType:(UTType *)type {
  return [self typeWithTag:m tagClass:UTTagClassMIMEType conformingToType:type];
}
+ (UTType *)exportedTypeWithIdentifier:(NSString *)i {
  return [self exportedTypeWithIdentifier:i conformingToType:apx_UTTypeData];
}
+ (UTType *)exportedTypeWithIdentifier:(NSString *)identifier conformingToType:(UTType *)parent {
  return [self typeWithIdentifier:identifier] ?: [self _apxUndeclared:identifier parent:parent];
}
+ (UTType *)importedTypeWithIdentifier:(NSString *)i { return [self exportedTypeWithIdentifier:i]; }
+ (UTType *)importedTypeWithIdentifier:(NSString *)i conformingToType:(UTType *)p {
  return [self exportedTypeWithIdentifier:i conformingToType:p];
}

- (NSString *)preferredFilenameExtension { return self._apxExtensions.firstObject; }
- (NSString *)preferredMIMEType { return self._apxMimes.firstObject; }
- (NSString *)localizedDescription { return _row ? @(_row->text) : _plist[@"UTTypeDescription"]; }
- (NSNumber *)version { return nil; }
- (NSURL *)referenceURL {
  NSString *s = _plist[@"UTTypeReferenceURL"];
  return s ? [NSURL URLWithString:s] : nil;
}
- (BOOL)isDynamic { return [_identifier hasPrefix:@"dyn."]; }
- (BOOL)isDeclared { return _row || _plist; }
- (BOOL)isPublicType { return [_identifier hasPrefix:@"public."]; }
- (NSDictionary *)tags {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  if (self._apxExtensions.count) d[UTTagClassFilenameExtension] = _extensions;
  if (self._apxMimes.count) d[UTTagClassMIMEType] = _mimes;
  return d;
}
- (NSSet<UTType *> *)supertypes {
  NSMutableSet *all = [NSMutableSet set];
  NSMutableArray<UTType *> *left = [NSMutableArray arrayWithObject:self];
  while (left.count) {
    UTType *t = left.lastObject;
    [left removeLastObject];
    for (NSString *name in t._apxParents) {
      UTType *parent = [UTType typeWithIdentifier:name];
      if (!parent || [all containsObject:parent]) continue;
      [all addObject:parent];
      [left addObject:parent];
    }
  }
  return all;
}
- (BOOL)conformsToType:(UTType *)type { return [self isEqual:type] || [self isSubtypeOfType:type]; }
- (BOOL)isSupertypeOfType:(UTType *)type { return [type isSubtypeOfType:self]; }
- (BOOL)isSubtypeOfType:(UTType *)type { return type && ![self isEqual:type] && [self.supertypes containsObject:type]; }
- (BOOL)isEqual:(id)o {
  return o == self || ([o isKindOfClass:[UTType class]] && [((UTType *)o)->_identifier isEqualToString:_identifier]);
}
- (NSUInteger)hash { return _identifier.hash; }
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_identifier forKey:@"identifier"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  return [UTType
      exportedTypeWithIdentifier:[c decodeObjectOfClass:[NSString class] forKey:@"identifier"] ?: @"public.data"];
}
- (NSString *)description { return _identifier; }
- (NSString *)debugDescription {
  return [NSString stringWithFormat:@"<%@ %p> %@ (%@)", self.class, (void *)self, _identifier,
          self.dynamic ? @"dynamic" : self.declared ? @"declared" : @"not declared"];
}
@end

static NSString *withExtension(NSString *name, UTType *type) {
  if ([[UTType typeWithFilenameExtension:name.pathExtension conformingToType:type] isDeclared]) return name;
  NSString *e = type.preferredFilenameExtension;
  return e ? [name stringByAppendingPathExtension:e] : name;
}
@implementation NSString (UTAdditions)
- (NSString *)stringByAppendingPathComponent:(NSString *)name conformingToType:(UTType *)type {
  return [self stringByAppendingPathComponent:withExtension(name, type)];
}
- (NSString *)stringByAppendingPathExtensionForType:(UTType *)type { return withExtension(self, type); }
@end
@implementation NSURL (UTAdditions)
- (NSURL *)URLByAppendingPathComponent:(NSString *)name conformingToType:(UTType *)type {
  return [self URLByAppendingPathComponent:withExtension(name, type)];
}
- (NSURL *)URLByAppendingPathExtensionForType:(UTType *)type {
  return
      [[self URLByDeletingLastPathComponent] URLByAppendingPathComponent:withExtension(self.lastPathComponent, type)];
}
@end

// ---- The older C functions ----
static UTType *typeOf(CFStringRef name) {
  return name ? [UTType exportedTypeWithIdentifier:(__bridge NSString *)name] : nil;
}
static CFTypeRef retained(id object) CF_RETURNS_RETAINED { return object ? CFBridgingRetain(object) : NULL; }
Boolean UTTypeEqual(CFStringRef a, CFStringRef b) {
  return a && b && CFStringCompare(a, b, kCFCompareCaseInsensitive) == 0;
}
Boolean UTTypeConformsTo(CFStringRef type, CFStringRef parent) {
  return UTTypeEqual(type, parent) || [typeOf(type) conformsToType:typeOf(parent)];
}
CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef tagClass, CFStringRef tag, CFStringRef parent) {
  return retained([UTType typeWithTag:(__bridge NSString *)tag tagClass:(__bridge NSString *)tagClass
                      conformingToType:typeOf(parent)]
                      .identifier);
}
CFArrayRef UTTypeCreateAllIdentifiersForTag(CFStringRef tagClass, CFStringRef tag, CFStringRef parent) {
  NSArray *all = [UTType typesWithTag:(__bridge NSString *)tag tagClass:(__bridge NSString *)tagClass
                     conformingToType:typeOf(parent)];
  return retained([all valueForKey:@"identifier"]);
}
CFArrayRef UTTypeCopyAllTagsWithClass(CFStringRef type, CFStringRef tagClass) {
  return retained([UTType typeWithIdentifier:(__bridge NSString *)type].tags[(__bridge NSString *)tagClass]);
}
CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef type, CFStringRef tagClass) {
  return retained(
      [[UTType typeWithIdentifier:(__bridge NSString *)type].tags[(__bridge NSString *)tagClass] firstObject]);
}
CFStringRef UTTypeCopyDescription(CFStringRef type) {
  return retained([UTType typeWithIdentifier:(__bridge NSString *)type].localizedDescription);
}
Boolean UTTypeIsDynamic(CFStringRef type) { return type && [(__bridge NSString *)type hasPrefix:@"dyn."]; }
Boolean UTTypeIsDeclared(CFStringRef type) { return [UTType typeWithIdentifier:(__bridge NSString *)type].declared; }
