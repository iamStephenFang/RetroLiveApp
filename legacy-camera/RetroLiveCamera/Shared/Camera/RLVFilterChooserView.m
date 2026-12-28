#import "RLVFilterChooserView.h"
#import "RLVFilterUI.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const CGFloat RLVFilterChooserTopInset = 16.0;
static const CGFloat RLVFilterChooserSideInset = 10.0;
static const CGFloat RLVFilterThumbnailSide = 58.0;
static const CGFloat RLVFilterCellWidth = 66.0;
static const CGFloat RLVFilterCellSpacing = 6.0;
static const CGFloat RLVFilterChooserHandleWidth = 36.0;
static const CGFloat RLVFilterChooserHandleHeight = 4.0;
static const CGFloat RLVFilterChooserHandleCenterY = 8.0;

@interface RLVFilterChooserCell : UIControl
@property (nonatomic, strong) UIImageView *thumbnailView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, assign) RLVCameraFilter filter;
@end

@implementation RLVFilterChooserCell

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;

        _thumbnailView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _thumbnailView.backgroundColor = [UIColor colorWithWhite:0.20 alpha:1.0];
        _thumbnailView.contentMode = UIViewContentModeScaleAspectFill;
        _thumbnailView.clipsToBounds = YES;
        _thumbnailView.userInteractionEnabled = NO;
        _thumbnailView.layer.cornerRadius = 11.0;
        _thumbnailView.layer.borderWidth = 1.0;
        [self addSubview:_thumbnailView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.font = [UIFont systemFontOfSize:11.0];
        _titleLabel.adjustsFontSizeToFitWidth = YES;
        _titleLabel.minimumScaleFactor = 0.75;
        _titleLabel.userInteractionEnabled = NO;
        [self addSubview:_titleLabel];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat thumbX = floor((CGRectGetWidth(self.bounds) - RLVFilterThumbnailSide) * 0.5);
    self.thumbnailView.frame = CGRectMake(thumbX, 2.0, RLVFilterThumbnailSide, RLVFilterThumbnailSide);
    self.titleLabel.frame = CGRectMake(0.0, CGRectGetMaxY(self.thumbnailView.frame) + 4.0,
                                       CGRectGetWidth(self.bounds), 14.0);
}

- (void)setHighlighted:(BOOL)highlighted
{
    [super setHighlighted:highlighted];
    self.thumbnailView.alpha = highlighted ? 0.65 : 1.0;
}

@end

@interface RLVFilterChooserView () <UIScrollViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, strong) UIView *grabberView;
@property (nonatomic, strong) UIPanGestureRecognizer *dismissPanGesture;
@property (nonatomic, strong) NSMutableArray *cells;
@end

@implementation RLVFilterChooserView

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.04 alpha:0.95];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        self.clipsToBounds = YES;
        _interactionEnabled = YES;
        _selectedFilter = RLVCameraFilterOriginal;
        _controlTransform = CGAffineTransformIdentity;

        UIView *separator = [[UIView alloc] initWithFrame:CGRectZero];
        separator.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        separator.userInteractionEnabled = NO;
        self.separator = separator;
        [self addSubview:separator];

        _scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
        _scrollView.backgroundColor = [UIColor clearColor];
        _scrollView.delegate = self;
        _scrollView.showsHorizontalScrollIndicator = NO;
        _scrollView.showsVerticalScrollIndicator = NO;
        _scrollView.alwaysBounceHorizontal = YES;
        _scrollView.alwaysBounceVertical = NO;
        _scrollView.scrollsToTop = NO;
        _scrollView.accessibilityLabel = NSLocalizedString(@"camera.filter.title", nil);
        [self addSubview:_scrollView];

        _grabberView = [[UIView alloc] initWithFrame:CGRectZero];
        _grabberView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.42];
        _grabberView.layer.cornerRadius = RLVFilterChooserHandleHeight * 0.5;
        _grabberView.userInteractionEnabled = NO;
        _grabberView.isAccessibilityElement = NO;
        [self addSubview:_grabberView];

        _dismissPanGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self
            action:@selector(handleDismissPan:)];
        _dismissPanGesture.delegate = self;
        _dismissPanGesture.maximumNumberOfTouches = 1;
        [self addGestureRecognizer:_dismissPanGesture];

        NSUInteger count = RLVCameraFilterCount();
        _cells = [NSMutableArray arrayWithCapacity:count];
        for (NSUInteger index = 0; index < count; index++) {
            RLVCameraFilter filter = (RLVCameraFilter)index;
            RLVFilterChooserCell *cell = [[RLVFilterChooserCell alloc] initWithFrame:CGRectZero];
            cell.filter = filter;
            NSString *name = RLVCameraFilterLocalizedName(filter);
            cell.titleLabel.text = name;
            cell.accessibilityLabel = name;
            cell.thumbnailView.image = RLVFilterSwatchImage(filter, RLVFilterThumbnailSide);
            [cell addTarget:self action:@selector(cellTapped:) forControlEvents:UIControlEventTouchUpInside];
            [_scrollView addSubview:cell];
            [_cells addObject:cell];
        }
        [self updateSelectionAppearance];
    }
    return self;
}

- (void)setControlTransform:(CGAffineTransform)controlTransform
{
    if (CGAffineTransformEqualToTransform(_controlTransform, controlTransform)) return;
    _controlTransform = controlTransform;
    [self setNeedsLayout];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    UIView *separator = self.separator;
    CGFloat hairline = 1.0 / MAX(1.0, [[UIScreen mainScreen] scale]);
    separator.frame = CGRectMake(0.0, 0.0, width, hairline);
    CGFloat contentHeight = height - hairline;
    self.scrollView.frame = CGRectMake(0.0, hairline, width, contentHeight);
    self.grabberView.bounds = CGRectMake(0.0, 0.0, RLVFilterChooserHandleWidth, RLVFilterChooserHandleHeight);
    self.grabberView.center = CGPointMake(width * 0.5, hairline + RLVFilterChooserHandleCenterY);
    [self bringSubviewToFront:self.grabberView];
    CGFloat cellHeight = MAX(0.0, height - RLVFilterChooserTopInset - 6.0);
    BOOL sideways = fabs(self.controlTransform.b) > 0.5 || fabs(self.controlTransform.c) > 0.5;
    CGFloat visualWidth = sideways ? cellHeight : RLVFilterCellWidth;
    CGFloat centerY = sideways ? contentHeight * 0.5
                               : RLVFilterChooserTopInset + cellHeight * 0.5;
    CGFloat x = RLVFilterChooserSideInset;
    for (RLVFilterChooserCell *cell in self.cells) {
        cell.bounds = CGRectMake(0.0, 0.0, RLVFilterCellWidth, cellHeight);
        cell.transform = self.controlTransform;
        cell.center = CGPointMake(x + visualWidth * 0.5, centerY);
        x += visualWidth + RLVFilterCellSpacing;
    }
    CGFloat contentWidth = x - RLVFilterCellSpacing + RLVFilterChooserSideInset;
    self.scrollView.contentSize = CGSizeMake(MAX(width, contentWidth), contentHeight);
    [self ensureSelectedCellVisible];
}

- (void)setSelectedFilter:(RLVCameraFilter)selectedFilter
{
    if (!RLVCameraFilterIsValid(selectedFilter)) selectedFilter = RLVCameraFilterOriginal;
    if (_selectedFilter == selectedFilter) {
        [self updateSelectionAppearance];
        return;
    }
    _selectedFilter = selectedFilter;
    [self updateSelectionAppearance];
}

- (void)setInteractionEnabled:(BOOL)interactionEnabled
{
    _interactionEnabled = interactionEnabled;
    self.scrollView.userInteractionEnabled = interactionEnabled;
    self.dismissPanGesture.enabled = interactionEnabled;
    for (RLVFilterChooserCell *cell in self.cells) cell.userInteractionEnabled = interactionEnabled;
}

- (void)updateSelectionAppearance
{
    UIColor *activeColor = RLVFilterActiveTintColor();
    UIColor *idleBorder = [UIColor colorWithWhite:1.0 alpha:0.22];
    for (RLVFilterChooserCell *cell in self.cells) {
        BOOL selected = cell.filter == self.selectedFilter;
        cell.thumbnailView.layer.borderColor = (selected ? activeColor : idleBorder).CGColor;
        cell.thumbnailView.layer.borderWidth = selected ? 2.0 : 1.0;
        cell.titleLabel.textColor = selected ? activeColor : [UIColor colorWithWhite:0.94 alpha:1.0];
        cell.accessibilityTraits = UIAccessibilityTraitButton |
            (selected ? UIAccessibilityTraitSelected : 0);
    }
    [self ensureSelectedCellVisible];
}

- (void)ensureSelectedCellVisible
{
    RLVFilterChooserCell *selectedCell = [self cellForFilter:self.selectedFilter];
    CGFloat visibleWidth = CGRectGetWidth(self.scrollView.bounds);
    if (!selectedCell || visibleWidth <= 0.0) return;
    CGRect visible = selectedCell.frame;
    CGFloat minX = CGRectGetMinX(visible) - RLVFilterChooserSideInset;
    CGFloat maxX = CGRectGetMaxX(visible) + RLVFilterChooserSideInset;
    CGFloat offsetX = self.scrollView.contentOffset.x;
    if (minX < offsetX) {
        [self.scrollView setContentOffset:CGPointMake(MAX(0.0, minX), 0.0) animated:NO];
    } else if (maxX > offsetX + visibleWidth) {
        CGFloat maxOffset = MAX(0.0, self.scrollView.contentSize.width - visibleWidth);
        [self.scrollView setContentOffset:CGPointMake(MIN(maxOffset, maxX - visibleWidth), 0.0) animated:NO];
    }
}

- (RLVFilterChooserCell *)cellForFilter:(RLVCameraFilter)filter
{
    NSUInteger index = (NSUInteger)filter;
    return index < [self.cells count] ? [self.cells objectAtIndex:index] : nil;
}

- (void)cellTapped:(id)sender
{
    if (!self.isInteractionEnabled) return;
    if (![sender isKindOfClass:[RLVFilterChooserCell class]]) return;
    RLVCameraFilter filter = [(RLVFilterChooserCell *)sender filter];
    if (!RLVCameraFilterIsValid(filter)) return;
    self.selectedFilter = filter;
    if ([self.delegate respondsToSelector:@selector(filterChooserView:didSelectFilter:)]) {
        [self.delegate filterChooserView:self didSelectFilter:filter];
    }
}

- (void)requestClose
{
    if ([self.delegate respondsToSelector:@selector(filterChooserViewDidRequestClose:)]) {
        [self.delegate filterChooserViewDidRequestClose:self];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer
{
    if (gestureRecognizer != self.dismissPanGesture) return YES;
    CGPoint velocity = [self.dismissPanGesture velocityInView:self];
    CGPoint translation = [self.dismissPanGesture translationInView:self];
    BOOL downwardVelocity = velocity.y > 0.0 && velocity.y > fabs(velocity.x);
    BOOL downwardTranslation = translation.y > 0.0 && translation.y > fabs(translation.x);
    return downwardVelocity || downwardTranslation;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer
{
    return gestureRecognizer == self.dismissPanGesture || otherGestureRecognizer == self.dismissPanGesture;
}

- (void)handleDismissPan:(UIPanGestureRecognizer *)panGesture
{
    if (!self.isInteractionEnabled) return;
    if (panGesture.state != UIGestureRecognizerStateEnded &&
        panGesture.state != UIGestureRecognizerStateRecognized) return;
    CGPoint translation = [panGesture translationInView:self];
    CGPoint velocity = [panGesture velocityInView:self];
    if (translation.y > 24.0 || velocity.y > 260.0) {
        [self requestClose];
    }
}

@end