// RTF (Microsoft's Rich Text Format Specification 1.9.1): text with fonts, sizes, weights, lines, colours, links, paragraphs, pictures, and tables,
// whose rows are paragraphs with a tab between the cells. RTFD: a folder with TXT.rtf and the files that it names.
#import <UIKit/NSAttributedString.h>
#import <UIKit/NSTextAttachment.h>
NSAttributedString *apx_rtf_read(NSData *data);  // nil: it is none
NSData *apx_rtf_write(NSAttributedString *text);
NSAttributedString *apx_rtfd_read(NSFileWrapper *folder);  // nil: it is none
NSFileWrapper *apx_rtfd_write(NSAttributedString *text);
NSString *apx_html_write(NSAttributedString *text, bool ascii);  // ascii: every other character as a number

// The bytes of an attachment's picture as PNG or JPEG, and the size that it is shown in; nil: it is no picture.
NSData *apx_attachment_picture(NSTextAttachment *a, bool *isJPEG, CGSize *size);
