#ifndef APX_CONTACTSUI_H
#define APX_CONTACTSUI_H
#import <Contacts/Contacts.h>
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class CNContactPickerViewController;
@interface CNContactProperty : NSObject
@property (nonatomic, readonly, copy) CNContact *contact;
@property (nonatomic, readonly, copy) NSString *key;
@property (nonatomic, readonly, nullable) id value;
@property (nonatomic, readonly, copy, nullable) NSString *identifier, *label;
@end
@protocol CNContactPickerDelegate <NSObject>
@optional
- (void)contactPickerDidCancel:(CNContactPickerViewController *)picker;
- (void)contactPicker:(CNContactPickerViewController *)picker didSelectContact:(CNContact *)contact;
- (void)contactPicker:(CNContactPickerViewController *)picker
    didSelectContactProperty:(CNContactProperty *)contactProperty;
- (void)contactPicker:(CNContactPickerViewController *)picker didSelectContacts:(NSArray<CNContact *> *)contacts;
- (void)contactPicker:(CNContactPickerViewController *)picker
    didSelectContactProperties:(NSArray<CNContactProperty *> *)contactProperties;
@end
@interface CNContactPickerViewController : UIViewController  // the contacts that the app saved
@property (nonatomic, copy, nullable) NSArray<NSString *> *displayedPropertyKeys;
@property (nonatomic, weak, nullable) id<CNContactPickerDelegate> delegate;
@property (nonatomic, copy, nullable) NSPredicate *predicateForEnablingContact;
@property (nonatomic, copy, nullable) NSPredicate *predicateForSelectionOfContact;
@property (nonatomic, copy, nullable) NSPredicate *predicateForSelectionOfProperty;
@end
@class CNContactViewController;
@protocol CNContactViewControllerDelegate <NSObject>
@optional
- (BOOL)contactViewController:(CNContactViewController *)viewController
    shouldPerformDefaultActionForContactProperty:(CNContactProperty *)property NS_SWIFT_NAME(contactViewController(_:shouldPerformDefaultActionFor:));
- (void)contactViewController:(CNContactViewController *)viewController didCompleteWithContact:(nullable CNContact *)contact
    NS_SWIFT_NAME(contactViewController(_:didCompleteWith:));
@end
@interface CNContactViewController : UIViewController  // the card of a contact, and the form to change it or to add one
+ (id<CNKeyDescriptor>)descriptorForRequiredKeys;
+ (instancetype)viewControllerForContact:(CNContact *)contact NS_SWIFT_NAME(init(for:));
+ (instancetype)viewControllerForUnknownContact:(CNContact *)contact NS_SWIFT_NAME(init(forUnknownContact:));
+ (instancetype)viewControllerForNewContact:(nullable CNContact *)contact NS_SWIFT_NAME(init(forNewContact:));
@property (nonatomic, strong, readonly) CNContact *contact;
@property (nonatomic, copy, nullable) NSArray *displayedPropertyKeys;
@property (nonatomic, weak, nullable) id<CNContactViewControllerDelegate> delegate;
@property (nonatomic, strong, nullable) CNContactStore *contactStore;
@property (nonatomic, strong, nullable) CNGroup *parentGroup;
@property (nonatomic, strong, nullable) CNContainer *parentContainer;
@property (nonatomic, copy, nullable) NSString *alternateName;
@property (nonatomic, copy, nullable) NSString *message;
@property (nonatomic, assign) BOOL allowsEditing;
@property (nonatomic, assign) BOOL allowsActions;
@property (nonatomic, assign) BOOL shouldShowLinkedContacts;
- (void)highlightPropertyWithKey:(NSString *)key identifier:(nullable NSString *)identifier;
@end
NS_ASSUME_NONNULL_END
#endif
