//
//  ShareViewController.m
//  ShareExtension
//
//  Created by Sam Steele on 7/22/14.
//  Copyright (c) 2014 IRCCloud, Ltd. All rights reserved.
//

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Intents/Intents.h>
#import "ShareViewController.h"
#import "BuffersTableView.h"
#import "UIColor+IRCCloud.h"
@import Firebase;

@implementation ShareViewController

- (void)presentationAnimationDidFinish {
    if(self->_conn.session.length) {
#ifdef ENTERPRISE
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"group.com.irccloud.enterprise.share"];
#else
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"group.com.irccloud.share"];
#endif
        if([d boolForKey:@"uploadsAvailable"]) {
            NSExtensionItem *input = self.extensionContext.inputItems.firstObject;
            NSExtensionItem *output = [input copy];
            output.attributedContentText = [[NSAttributedString alloc] initWithString:self.contentText attributes:nil];
            
            if(output.attachments.count) {
                NSItemProvider *i = nil;
                for(NSItemProvider *p in output.attachments) {
                    if([p hasItemConformingToTypeIdentifier:UTTypeURL.identifier] && ![p hasItemConformingToTypeIdentifier:UTTypeFileURL.identifier]) {
                        NSLog(@"Attachment has a public URL");
                        i = p;
                        break;
                    }
                }
                if(!i) {
                    for(NSItemProvider *p in output.attachments) {
                        if(([p hasItemConformingToTypeIdentifier:UTTypeFileURL.identifier] && ![p hasItemConformingToTypeIdentifier:UTTypeImage.identifier]) || [p hasItemConformingToTypeIdentifier:UTTypeMovie.identifier]) {
                            NSLog(@"Attachment is file URL");
                            i = p;
                            break;
                        }
                    }
                }
                if(!i) {
                    for(NSItemProvider *p in output.attachments) {
                        if([p hasItemConformingToTypeIdentifier:UTTypeImage.identifier]) {
                            NSLog(@"Attachment is image");
                            i = p;
                            break;
                        }
                    }
                }
                if(!i)
                    i = output.attachments.firstObject;
                
                NSItemProviderCompletionHandler imageHandler = ^(UIImage *item, NSError *error) {
                    NSLog(@"Uploading image to IRCCloud");
                    self->_item = item;
                    if([i hasItemConformingToTypeIdentifier:UTTypePNG.identifier])
                        [self->_fileUploader uploadPNG:item];
                    else
                        [self->_fileUploader uploadImage:item];
                    if(!self->_filename)
                        self->_filename = self->_fileUploader.originalFilename;
                    [[NSOperationQueue mainQueue] addOperationWithBlock:^{
                        [self reloadConfigurationItems];
                        [self validateContent];
                    }];
                };
                
                NSItemProviderCompletionHandler urlHandler = ^(NSURL *item, NSError *error) {
                    if([i hasItemConformingToTypeIdentifier:UTTypeImage.identifier] && ![item.pathExtension.lowercaseString isEqualToString:@"gif"] && ![item.pathExtension.lowercaseString isEqualToString:@"png"]) {
                            self->_fileUploader.originalFilename = [[item pathComponents] lastObject];
                        [i loadItemForTypeIdentifier:UTTypeImage.identifier options:nil completionHandler:imageHandler];
                    } else {
                        NSLog(@"Uploading file to IRCCloud");
                        [i hasItemConformingToTypeIdentifier:UTTypeMovie.identifier]?[self->_fileUploader uploadVideo:item]:[self->_fileUploader uploadFile:item];
                        if(!self->_filename)
                            self->_filename = self->_fileUploader.originalFilename;
                        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
                            [self reloadConfigurationItems];
                            [self validateContent];
                        }];
                    }
                };
                
                if([i hasItemConformingToTypeIdentifier:UTTypeFileURL.identifier]) {
                    [i loadItemForTypeIdentifier:UTTypeFileURL.identifier options:nil completionHandler:urlHandler];
                } else if([i hasItemConformingToTypeIdentifier:UTTypeURL.identifier]) {
                    self->_fileUploader = nil;
                    [self reloadConfigurationItems];
                    [self validateContent];
                } else if([i hasItemConformingToTypeIdentifier:UTTypeMovie.identifier]) {
                    [i loadItemForTypeIdentifier:UTTypeMovie.identifier options:nil completionHandler:urlHandler];
                } else if([i hasItemConformingToTypeIdentifier:UTTypeImage.identifier]) {
                    [i loadItemForTypeIdentifier:UTTypeImage.identifier options:nil completionHandler:imageHandler];
                } else {
                    self->_uploadStarted = YES;
                }
            }
        } else {
            self->_uploadStarted = YES;
        }
    } else {
        UIAlertController *c = [UIAlertController alertControllerWithTitle:@"Not Logged in" message:@"Please login to the IRCCloud app before sharing." preferredStyle:UIAlertControllerStyleAlert];
        [c addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
            [self cancel];
        }]];
        [self presentViewController:c animated:YES completion:nil];
    }
}

- (void)viewDidLoad {
    if([FIROptions defaultOptions]) {
        [FIRApp configure];
    }
    __weak ShareViewController *weakSelf = self;
    self->_resultHandler = ^(IRCCloudJSONObject *result) {
        NSLog(@"Say result: %@", result);
        [weakSelf.extensionContext completeRequestReturningItems:nil completionHandler:nil];
        AudioServicesPlaySystemSound(weakSelf.sound);
    };
    [UIColor setTheme:@"dawn"];
    NSString *theme = [UITraitCollection currentTraitCollection].userInterfaceStyle == UIUserInterfaceStyleDark?@"midnight":@"dawn";
    [UIColor setTheme:theme];
    self.view.window.overrideUserInterfaceStyle = self.view.overrideUserInterfaceStyle = [theme isEqualToString:@"dawn"]?UIUserInterfaceStyleLight:UIUserInterfaceStyleDark;
    [super viewDidLoad];
    self.textView.superview.superview.superview.superview.backgroundColor = [UIColor contentBackgroundColor];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(backlogComplete:)
                                                 name:kIRCCloudBacklogCompletedNotification object:nil];
#ifdef ENTERPRISE
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"group.com.irccloud.enterprise.share"];
#else
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"group.com.irccloud.share"];
#endif
    IRCCLOUD_HOST = [d objectForKey:@"host"];
    IRCCLOUD_PATH = [d objectForKey:@"path"];
    self->_fileUploader = [[FileUploader alloc] init];
    self->_fileUploader.delegate = self;
    [[NSUserDefaults standardUserDefaults] setObject:[d objectForKey:@"cacheVersion"] forKey:@"cacheVersion"];
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{@"fontSize":@([UIFontDescriptor preferredFontDescriptorWithTextStyle:UIFontTextStyleBody].pointSize * 0.8)}];
    if([d objectForKey:@"fontSize"])
        [[NSUserDefaults standardUserDefaults] setObject:[d objectForKey:@"fontSize"] forKey:@"fontSize"];
    [NetworkConnection sync];
    self->_conn = [NetworkConnection sharedInstance];
    self->_buffer = nil;
    if(self->_conn.session.length) {
        if([BuffersDataSource sharedInstance].count && _conn.userInfo) {
            [self backlogComplete:nil];
        }
        [self->_conn connect:YES];
    }
    [self.navigationController.navigationBar setStandardAppearance:[UINavigationBar appearance].standardAppearance];
    [self.navigationController.navigationBar setScrollEdgeAppearance:[UINavigationBar appearance].scrollEdgeAppearance];
    [self.navigationController.navigationBar setCompactAppearance:[UINavigationBar appearance].compactAppearance];
    [self.navigationController.navigationBar setCompactScrollEdgeAppearance:[UINavigationBar appearance].compactScrollEdgeAppearance];
    self.title = @"IRCCloud";
    self->_sound = 1001;
    self.textView.returnKeyType = UIReturnKeySend;
    self.textView.delegate = self;
}

-(BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if([text isEqualToString:@"\n"]) {
        [self didSelectPost];
        return NO;
    }
    return YES;
}

- (void)backlogComplete:(NSNotification *)n {
    if(self.extensionContext && [self.extensionContext.intent isKindOfClass:INSendMessageIntent.class]) {
        INSendMessageIntent *intent = (INSendMessageIntent *)self.extensionContext.intent;
        INPerson *person = intent.recipients.firstObject;
        if(person && [person.customIdentifier hasPrefix:@"irccloud://"]) {
            NSString *ident = [person.customIdentifier substringFromIndex:11];
            NSUInteger sep = [ident rangeOfString:@"/"].location;
            int cid = [ident substringToIndex:sep].intValue;
            NSString *to = [ident substringFromIndex:sep + 1];
            Buffer *b = [[Buffer alloc] init];
            b.bid = -1;
            b.cid = cid;
            b.name = to;
            self->_buffer = b;
        }
    }
    if(!self->_buffer)
        self->_buffer = [[BuffersDataSource sharedInstance] getBuffer:[[self->_conn.userInfo objectForKey:@"last_selected_bid"] intValue]];
    if(!self->_buffer)
        self->_buffer = [[BuffersDataSource sharedInstance] getBuffer:[BuffersDataSource sharedInstance].mostRecentBid];
    [[NSOperationQueue mainQueue] addOperationWithBlock:^{
        [self reloadConfigurationItems];
        [self validateContent];
    }];
}

- (BOOL)isContentValid {
    if(self->_fileUploader && !self->_uploadStarted)
        return NO;
    return _conn.session.length && _buffer != nil && ![self->_buffer.type isEqualToString:@"console"];
}

- (void)didSelectPost {
    NSExtensionItem *input = self.extensionContext.inputItems.firstObject;
    NSExtensionItem *output = [input copy];
    output.attributedContentText = [[NSAttributedString alloc] initWithString:self.contentText attributes:nil];

    if(self->_buffer == nil || self->_buffer.name == nil) {
        return;
    }
    
    if(output.attachments.count) {
        if(self->_fileUploader.originalFilename) {
            NSLog(@"Setting filename, bid, and message for IRCCloud upload");
            self->_fileUploader.to = @[@{@"cid":@(self->_buffer.cid), @"to":self->_buffer.name}];
            [self->_fileUploader setFilename:self->_filename message:self.contentText];
            if(!self->_fileUploader.finished) {
                [[NSOperationQueue mainQueue] addOperationWithBlock:^{
                    [self.extensionContext completeRequestReturningItems:@[output] completionHandler:nil];
                }];
            }
        } else {
            NSItemProvider *i = nil;
            for(NSItemProvider *p in output.attachments) {
                if([p hasItemConformingToTypeIdentifier:UTTypeURL.identifier] && ![p hasItemConformingToTypeIdentifier:UTTypeFileURL.identifier]) {
                    i = p;
                    break;
                }
            }
            if(!i) {
                for(NSItemProvider *p in output.attachments) {
                    if([p hasItemConformingToTypeIdentifier:UTTypeImage.identifier]) {
                        i = p;
                        break;
                    }
                }
            }
            if(!i)
                i = output.attachments.firstObject;

            NSItemProviderCompletionHandler imageHandler = ^(UIImage *item, NSError *error) {
                self->_fileUploader.to = @[@{@"cid":@(self->_buffer.cid), @"to":self->_buffer.name}];
                [self->_fileUploader setFilename:self->_filename message:self.contentText];
                [self->_fileUploader uploadImage:item];
                if(!self->_fileUploader.finished) {
                    [[NSOperationQueue mainQueue] addOperationWithBlock:^{
                        [self.extensionContext completeRequestReturningItems:nil completionHandler:nil];
                    }];
                }
            };
            
            NSItemProviderCompletionHandler urlHandler = ^(NSURL *item, NSError *error) {
                if([item.scheme isEqualToString:@"file"] && [i hasItemConformingToTypeIdentifier:UTTypeImage.identifier]) {
                    [i loadItemForTypeIdentifier:UTTypeImage.identifier options:nil completionHandler:imageHandler];
                } else {
                    if(self.contentText.length)
                        [self->_conn say:[NSString stringWithFormat:@"%@ %@",self.contentText,item.absoluteString] to:self->_buffer.name cid:self->_buffer.cid handler:self->_resultHandler];
                    else
                        [self->_conn say:item.absoluteString to:self->_buffer.name cid:self->_buffer.cid handler:self->_resultHandler];
                }
            };
            
            if([i hasItemConformingToTypeIdentifier:UTTypeURL.identifier]) {
                [i loadItemForTypeIdentifier:UTTypeURL.identifier options:nil completionHandler:urlHandler];
            } else if([i hasItemConformingToTypeIdentifier:UTTypeMovie.identifier]) {
                [i loadItemForTypeIdentifier:UTTypeMovie.identifier options:nil completionHandler:urlHandler];
            } else if([i hasItemConformingToTypeIdentifier:UTTypeImage.identifier]) {
                [i loadItemForTypeIdentifier:UTTypeImage.identifier options:nil completionHandler:imageHandler];
            } else if([i hasItemConformingToTypeIdentifier:UTTypePlainText.identifier]) {
                [self->_conn say:self.contentText to:self->_buffer.name cid:self->_buffer.cid handler:self->_resultHandler];
            } else {
                NSLog(@"Unknown attachment type: %@", output.attachments.firstObject);
                [self.extensionContext completeRequestReturningItems:nil completionHandler:nil];
                AudioServicesPlaySystemSound(self->_sound);
            }
        }
    } else {
        [self->_conn say:self.contentText to:self->_buffer.name cid:self->_buffer.cid handler:self->_resultHandler];
    }
}

- (NSArray *)configurationItems {
    if(self->_conn.session.length) {
        SLComposeSheetConfigurationItem *bufferConfigItem = [[SLComposeSheetConfigurationItem alloc] init];
        bufferConfigItem.title = @"Conversation";
        if(self->_buffer) {
            if(![self->_buffer.type isEqualToString:@"console"])
                bufferConfigItem.value = self->_buffer.displayName;
            else
                bufferConfigItem.value = nil;
        } else {
            bufferConfigItem.valuePending = YES;
        }
        
        bufferConfigItem.tapHandler = ^() {
            BuffersTableView *b = [[BuffersTableView alloc] initWithStyle:UITableViewStylePlain];
            [b setPreferredContentSize:CGSizeMake(self.navigationController.preferredContentSize.width, [BuffersDataSource sharedInstance].count * 42)];
            b.navigationItem.title = @"Conversations";
            b.delegate = self;
            [self pushConfigurationViewController:b];
        };

#ifdef ENTERPRISE
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"group.com.irccloud.enterprise.share"];
#else
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"group.com.irccloud.share"];
#endif
        if(self->_fileUploader && [d boolForKey:@"uploadsAvailable"]) {
            NSExtensionItem *input = self.extensionContext.inputItems.firstObject;
            NSExtensionItem *output = [input copy];
            output.attributedContentText = [[NSAttributedString alloc] initWithString:self.contentText attributes:nil];
            
            if(output.attachments.count && ([output.attachments.firstObject hasItemConformingToTypeIdentifier:UTTypeImage.identifier] || [output.attachments.firstObject hasItemConformingToTypeIdentifier:UTTypeMovie.identifier])) {
                SLComposeSheetConfigurationItem *filenameConfigItem = [[SLComposeSheetConfigurationItem alloc] init];
                filenameConfigItem.title = @"Filename";
                if(self->_filename)
                    filenameConfigItem.value = self->_filename;
                else
                    filenameConfigItem.valuePending = YES;
                
                filenameConfigItem.tapHandler = ^() {
                    [self.view.window endEditing:YES];
                    UIAlertController *c = [UIAlertController alertControllerWithTitle:@"Enter a Filename" message:nil preferredStyle:UIAlertControllerStyleAlert];
                    [c addTextFieldWithConfigurationHandler:^(UITextField *textField) {
                        textField.text = self->_filename;
                        textField.delegate = self;
                        textField.placeholder = @"Filename";
                        textField.tintColor = [UIColor isDarkTheme]?[UIColor whiteColor]:[UIColor blackColor];
                    }];
                    [c addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                        self->_filename = [[c.textFields objectAtIndex:0] text];
                        [self reloadConfigurationItems];
                    }]];
                    
                    [self presentViewController:c animated:YES completion:nil];
                };
                
                if(!self->_uploadStarted) {
                    SLComposeSheetConfigurationItem *exporting = [[SLComposeSheetConfigurationItem alloc] init];
                    exporting.title = [output.attachments.firstObject hasItemConformingToTypeIdentifier:UTTypeMovie.identifier]?@"Exporting Video":@"Resizing Photo";
                    exporting.valuePending = YES;

                    return @[filenameConfigItem, bufferConfigItem, exporting];
                } else {
                    return @[filenameConfigItem, bufferConfigItem];
                }
            } else {
                return @[bufferConfigItem];
            }
        } else {
            return @[bufferConfigItem];
        }
    } else {
        return nil;
    }
}

-(void)textFieldDidBeginEditing:(UITextField *)textField {
    if(textField.text.length) {
        textField.selectedTextRange = [textField textRangeFromPosition:textField.beginningOfDocument
                                                            toPosition:([textField.text rangeOfString:@"."].location != NSNotFound)?[textField positionFromPosition:textField.beginningOfDocument offset:[textField.text rangeOfString:@"." options:NSBackwardsSearch].location]:textField.endOfDocument];
    }
}

-(void)bufferSelected:(int)bid {
    Buffer *b = [[BuffersDataSource sharedInstance] getBuffer:bid];
    if(b && ![b.type isEqualToString:@"console"]) {
        self->_buffer = b;
        [self reloadConfigurationItems];
        [self validateContent];
        [self popConfigurationViewController];
    }
}

-(void)bufferLongPressed:(int)bid rect:(CGRect)rect {
    
}

-(void)dismissKeyboard {
    
}

-(void)fileUploadProgress:(float)progress {
    if(!self->_uploadStarted) {
        NSLog(@"File upload started");
        self->_uploadStarted = YES;
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            [self reloadConfigurationItems];
            [self validateContent];
        }];
    }
}

-(void)fileUploadDidFail:(NSString *)reason {
    NSLog(@"File upload failed: %@", reason);
    
    NSString *msg;
    if([reason isEqualToString:@"upload_limit_reached"]) {
        msg = @"Sorry, you can’t upload more than 100 MB of files.  Delete some uploads and try again.";
    } else if([reason isEqualToString:@"upload_already_exists"]) {
        msg = @"You’ve already uploaded this file";
    } else if([reason isEqualToString:@"banned_content"]) {
        msg = @"Banned content";
    } else {
        msg= @"Failed to upload file. Please try again shortly.";
    }

    UIAlertController *c = [UIAlertController alertControllerWithTitle:@"Upload Failed" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [c addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [self cancel];
        [self.extensionContext completeRequestReturningItems:nil completionHandler:nil];
    }]];
    
    [[NSOperationQueue mainQueue] addOperationWithBlock:^{
        [self presentViewController:c animated:YES completion:nil];
    }];
}

-(void)fileUploadTooLarge {
    NSLog(@"File upload too large");
    UIAlertController *c = [UIAlertController alertControllerWithTitle:@"Upload Failed" message:@"Sorry, you can’t upload files larger than 15 MB" preferredStyle:UIAlertControllerStyleAlert];
    [c addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [self cancel];
        [self.extensionContext completeRequestReturningItems:nil completionHandler:nil];
    }]];
    
    [[NSOperationQueue mainQueue] addOperationWithBlock:^{
        [self presentViewController:c animated:YES completion:nil];
    }];
}

-(void)fileUploadDidFinish {
    NSLog(@"File upload successful");
    [self->_conn disconnect];
    AudioServicesPlaySystemSound(self->_sound);
    [[NSOperationQueue mainQueue] addOperationWithBlock:^{
        [self.extensionContext completeRequestReturningItems:nil completionHandler:nil];
    }];
}

-(void)fileUploadWasCancelled {
}

-(void)spamSelected:(int)cid {
    
}

-(void)addNetwork {
    
}
@end
