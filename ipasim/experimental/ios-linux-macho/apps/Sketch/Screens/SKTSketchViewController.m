#import "SKTSketchViewController.h"

#import "SKTCanvasView.h"
#import "SKTDocument.h"
#import "SKTLayersViewController.h"
#import "SKTPaletteView.h"
#import "SKTStickerView.h"

@interface SKTSketchViewController () <SKTCanvasViewDelegate, SKTStickerViewDelegate>
@property (nonatomic) SKTDocument *document;
@property (nonatomic) SKTCanvasView *canvas;
@property (nonatomic) SKTPaletteView *palette;
@property (nonatomic) UILabel *statusLabel;
@property (nonatomic) UIBarButtonItem *undoItem, *redoItem, *clearItem, *exportItem;
@end

@implementation SKTSketchViewController

- (instancetype)initWithDocument:(SKTDocument *)document {
    if (self = [super initWithNibName:nil bundle:nil]) {
        _document = document;
        self.title = @"Sketch";
    }
    return self;
}

// Shaking, and the three-finger gestures, find the document's undo manager through the responder chain.
- (NSUndoManager *)undoManager { return self.document.undoManager; }
- (BOOL)canBecomeFirstResponder { return YES; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    self.statusLabel = [UILabel new];
    self.statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    self.statusLabel.textColor = UIColor.secondaryLabelColor;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.accessibilityIdentifier = @"status";

    self.canvas = [[SKTCanvasView alloc] initWithDocument:self.document];
    self.canvas.delegate = self;
    self.canvas.clipsToBounds = YES;

    self.palette = [SKTPaletteView new];
    [self.palette addTarget:self action:@selector(penChanged:) forControlEvents:UIControlEventValueChanged];
    [self penChanged:self.palette];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSDictionary<NSString *, UIView *> *views = @{@"status" : self.statusLabel, @"canvas" : self.canvas, @"palette" : self.palette};
    for (NSString *name in views) {
        views[name].translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:views[name]];
        [views[name].leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor].active = YES;
        [views[name].trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor].active = YES;
    }
    [NSLayoutConstraint activateConstraints:@[ [self.statusLabel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4],
                                               [self.palette.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor] ]];
    [NSLayoutConstraint activateConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:[status]-4-[canvas][palette]"
                                                                                    options:0
                                                                                    metrics:nil
                                                                                      views:views]];
    [self setUpBars];

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(documentChanged:) name:SKTDocumentDidChangeNotification object:self.document];
    for (NSNotificationName name in @[ NSUndoManagerDidCloseUndoGroupNotification, NSUndoManagerDidUndoChangeNotification,
                                       NSUndoManagerDidRedoChangeNotification ]) {
        [center addObserver:self selector:@selector(updateItems) name:name object:self.document.undoManager];
    }
    [self documentChanged:nil];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self becomeFirstResponder];
}

- (void)setUpBars {
    __weak typeof(self) weakSelf = self;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Layers"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(showLayers:)];
    self.exportItem = [[UIBarButtonItem alloc] initWithTitle:@"Export"
                                                       style:UIBarButtonItemStyleDone
                                                      target:self
                                                      action:@selector(export:)];
    self.navigationItem.rightBarButtonItem = self.exportItem;

    self.undoItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemUndo
                                                           primaryAction:[UIAction actionWithHandler:^(UIAction *action) {
        [weakSelf.document.undoManager undo];
    }]];
    self.redoItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRedo
                                                           primaryAction:[UIAction actionWithHandler:^(UIAction *action) {
        [weakSelf.document.undoManager redo];
    }]];
    self.clearItem = [[UIBarButtonItem alloc] initWithTitle:@"Clear"
                                                      style:UIBarButtonItemStylePlain
                                                     target:self
                                                     action:@selector(clear:)];
    UIBarButtonItem *star = [[UIBarButtonItem alloc] initWithTitle:@"Add Star"
                                                             style:UIBarButtonItemStylePlain
                                                            target:self
                                                            action:@selector(addStar:)];
    self.toolbarItems = @[ self.undoItem, [UIBarButtonItem fixedSpaceItemOfWidth:16], self.redoItem,
                           [UIBarButtonItem flexibleSpaceItem], star, [UIBarButtonItem flexibleSpaceItem], self.clearItem ];
}

- (void)updateItems {
    NSUndoManager *undoManager = self.document.undoManager;
    self.undoItem.enabled = undoManager.canUndo;
    self.undoItem.accessibilityLabel = undoManager.undoMenuItemTitle;
    self.redoItem.enabled = undoManager.canRedo;
    self.redoItem.accessibilityLabel = undoManager.redoMenuItemTitle;
    self.clearItem.enabled = self.document.activeLayer.strokes.count > 0;
    self.exportItem.enabled = self.document.hasContent;
}

- (void)documentChanged:(NSNotification *)note {
    SKTLayer *layer = self.document.activeLayer;
    self.statusLabel.text = [NSString stringWithFormat:@"%@: %@", layer.name, layer.strokeCountText];
    [self updateStickers];
    [self updateItems];
}

- (void)updateStickers {
    NSMutableArray<SKTSticker *> *missing = [self.document.stickers mutableCopy];
    for (SKTStickerView *view in self.canvas.subviews) {
        if ([missing containsObject:view.sticker]) {
            [missing removeObject:view.sticker];
            [view update];
        } else {
            [view removeFromSuperview];
        }
    }
    for (SKTSticker *sticker in missing) {
        SKTStickerView *view = [[SKTStickerView alloc] initWithSticker:sticker];
        view.delegate = self;
        [self.canvas addSubview:view];
    }
}

#pragma mark - Actions

- (void)penChanged:(SKTPaletteView *)palette {
    self.canvas.strokeColor = palette.color;
    self.canvas.strokeWidth = palette.width;
}

- (void)showLayers:(UIBarButtonItem *)sender {
    SKTLayersViewController *layers = [[SKTLayersViewController alloc] initWithDocument:self.document];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:layers];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    navigation.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.mediumDetent,
                                                        UISheetPresentationControllerDetent.largeDetent ];
    navigation.sheetPresentationController.prefersGrabberVisible = YES;
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)clear:(id)sender {
    [self.document clearActiveLayer];
}

- (void)addStar:(id)sender {
    SKTSticker *sticker = [SKTSticker new];
    sticker.center = CGPointMake(CGRectGetMidX(self.canvas.bounds), CGRectGetMidY(self.canvas.bounds));
    [self.document addSticker:sticker];
    UIView *view = self.canvas.subviews.lastObject;
    view.alpha = 0;
    [UIView animateWithDuration:0.25 animations:^{ view.alpha = 1; }];
}

- (void)export:(id)sender {
    CGRect bounds = self.canvas.bounds;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 2;
    format.opaque = YES;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:bounds.size format:format];
    NSData *png = [renderer PNGDataWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.whiteColor setFill];
        [context fillRect:bounds];
        for (SKTLayer *layer in self.document.layers) {
            if (layer.isVisible) [layer.strokes makeObjectsPerformSelector:@selector(draw)];
        }
        for (SKTStickerView *view in self.canvas.subviews) {
            CGContextSaveGState(context.CGContext);
            CGContextTranslateCTM(context.CGContext, view.center.x, view.center.y);
            CGContextConcatCTM(context.CGContext, view.transform);
            CGContextTranslateCTM(context.CGContext, -CGRectGetMidX(view.bounds), -CGRectGetMidY(view.bounds));
            [view.layer renderInContext:context.CGContext];
            CGContextRestoreGState(context.CGContext);
        }
    }];

    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *folder = [files URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *url;
    NSUInteger number = 1;
    do {
        url = [folder URLByAppendingPathComponent:[NSString stringWithFormat:@"Sketch %lu.png", (unsigned long)number++]];
    } while ([files fileExistsAtPath:url.path]);

    NSError *error;
    if (![png writeToURL:url options:NSDataWritingAtomic error:&error]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"The picture was not saved"
                                                                       message:error.localizedDescription
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIImage *saved = [UIImage imageWithContentsOfFile:url.path];
    self.statusLabel.text = [NSString stringWithFormat:@"Saved %@, %.0f × %.0f", url.lastPathComponent, saved.size.width * saved.scale,
                                                       saved.size.height * saved.scale];
}

#pragma mark - Canvas and stickers

- (void)canvasView:(SKTCanvasView *)canvas didFinishStroke:(SKTStroke *)stroke {
    [self.document addStroke:stroke];
}

- (void)stickerView:(SKTStickerView *)view didMoveTo:(SKTSticker *)state {
    [self.document changeSticker:view.sticker to:state actionName:@"Move Sticker"];
    self.statusLabel.text = [NSString stringWithFormat:@"Star: %.0f %%, %.0f°", state.scale * 100, state.angle * 180 / M_PI];
}

- (UIMenu *)menuForStickerView:(SKTStickerView *)view {
    SKTSticker *sticker = view.sticker;
    SKTDocument *document = self.document;
    UIAction *duplicate = [UIAction actionWithTitle:@"Duplicate"
                                              image:[UIImage systemImageNamed:@"plus.square.on.square"]
                                         identifier:nil
                                            handler:^(UIAction *action) {
        SKTSticker *copy = [sticker copy];
        copy.center = CGPointMake(sticker.center.x + 40, sticker.center.y + 40);
        [document addSticker:copy];
    }];
    UIAction *turn = [UIAction actionWithTitle:@"Turn Upside Down"
                                         image:[UIImage systemImageNamed:@"rotate.right"]
                                    identifier:nil
                                       handler:^(UIAction *action) {
        SKTSticker *turned = [sticker copy];
        turned.angle = fmod(sticker.angle + M_PI, 2 * M_PI);
        [document changeSticker:sticker to:turned actionName:@"Turn Sticker"];
    }];
    UIAction *delete = [UIAction actionWithTitle:@"Delete"
                                           image:[UIImage systemImageNamed:@"trash"]
                                      identifier:nil
                                         handler:^(UIAction *action) {
        [document removeSticker:sticker];
    }];
    delete.attributes = UIMenuElementAttributesDestructive;
    return [UIMenu menuWithTitle:@"" children:@[ duplicate, turn, delete ]];
}

@end
