package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.webkit.MimeTypeMap;

/** Types of file names, and names of types. */
final class Mimes {
  private Mimes() {}
  private static final String NAMES = "3g2 3gp 3gpp 7z aac abw ai aif aifc aiff amr apk apks appcache arw asc asf asx atom avi avif awb azw azw3 bat bib bin bmp book bz bz2 c cab cbr cbz cc cer cfg cgi class com conf cpp cr2 crl crt css csv cue cur dat db deb dex diff djvu dmg dng doc docm docx dot dotx dtd dvi eml eot eps epub exe f4v flac flv gif go gpx gz gzip h heic heics heif heifs hpp htm html icns ico ics img imy ini iso jad jar java jks jnlp jpe jpeg jpg js json jsonld key kml kmz ksh kt latex log lua m1v m2ts m2v m3u m3u8 m4a m4b m4p m4r m4v mbox md mdb mht mhtml mid midi mjs mka mkv mng mobi mov movie mp1 mp2 mp3 mp4 mp4a mp4v mpeg mpeg4 mpg mpga mpk msi mts mxmf nef numbers nrw o odb odc odf odg odi odm odp ods odt oga ogg ogv ogx opus orf ota otf otg otp ots ott p12 pages pas patch pbm pcx pdf pef pem pfx pgm pgp php pl png pnm po ppm pps ppsx ppt pptm pptx prc ps psd py qt ra raf ram rar rb rdf rm rmi roff rpm rss rtf rtttl rtx rw2 s sh sig smf snd so spx sql srt srw svg svgz swf t tar tcl tex texi text tgz tif tiff tmx torrent tr ts tsv ttc ttf txt vcf vcs vtt war wasm wav wax wbmp weba webarchive webm webmanifest webp wm wma wml wmv wmx woff woff2 wpl wrf wvx xap xbm xcf xhtml xla xls xlsm xlsx xlt xltx xmf xml xpi xpm xsd xsl xslt xspf xul xwd yaml yml yt z zip";
  static void check() {
    MimeTypeMap map = MimeTypeMap.getSingleton();
    for (int part = 0; part < 6; part++) {
      int k = part;
      fact("mime.types." + part, () -> {
        StringBuilder out = new StringBuilder();
        String[] all = NAMES.split(" ");
        for (int i = k; i < all.length; i += 6) out.append(all[i]).append('=').append(map.getMimeTypeFromExtension(all[i])).append(' ');
        return out;
      });
      fact("mime.back." + part, () -> {
        StringBuilder out = new StringBuilder();
        String[] all = NAMES.split(" ");
        java.util.TreeSet<String> types = new java.util.TreeSet<>();
        for (int i = k; i < all.length; i += 6) if (map.hasExtension(all[i])) types.add(map.getMimeTypeFromExtension(all[i]));
        for (String t : types) out.append(t).append('=').append(map.getExtensionFromMimeType(t)).append(' ');
        return out;
      });
    }
    fact("mime.others", () -> {
      StringBuilder out = new StringBuilder();
      for (String t : "text/xml image/jpg audio/mp3 audio/x-mpeg audio/wav audio/x-aac audio/x-flac application/javascript text/javascript application/x-javascript application/x-zip-compressed application/x-gzip application/gzip application/zip image/x-icon image/vnd.microsoft.icon image/bmp video/x-msvideo video/avi application/octet-stream TEXT/HTML */* image/* application/x-pdf text/x-markdown application/ogg audio/x-ms-wma audio/midi application/x-rar-compressed application/vnd.rar text/rtf application/rtf font/woff2 application/font-woff".split(" "))
        out.append(t).append('=').append(map.getExtensionFromMimeType(t)).append(' ');
      return out;
    });
  }
}
