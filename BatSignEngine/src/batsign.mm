//
//  batsign.mm
//  BatSign Engine
//
//  Created by HAHALOSAH on 5/22/24.
//

#include "batsign.hpp"
#include "common.h"
#include "openssl.h"
#include "macho.h"
#include "bundle.h"
#include "openssl.h"
#include "timer.h"
#include "archive.h"

#include <openssl/ocsp.h>
#include <openssl/x509.h>
#include <openssl/pem.h>
#include <openssl/bio.h>
#include <openssl/ssl.h>
#include <openssl/err.h>
#include <openssl/asn1.h>

extern "C" {

bool CheckIfSigned(NSString *filePath) {
	ZTimer gtimer;
	@autoreleasepool {
		std::string filePathStr = [filePath UTF8String];
		
		ZMachO machO;
		bool initSuccess = machO.Init(filePathStr.c_str());
		if (!initSuccess) {
			gtimer.Print(">>> Failed to initialize ZMachO.");
			return false;
		}
		
		bool success = machO.CheckSignature();
		
		machO.Free();
		
		if (success) {
			gtimer.Print(">>> MachO is signed!");
			return true;
		} else {
			gtimer.Print(">>> MachO is not signed.");
			return false;
		}
	}
}

bool InjectDyLib(NSString *filePath, NSString *dylibPath, bool weakInject) {
	ZTimer gtimer;
	@autoreleasepool {
		std::string filePathStr = [filePath UTF8String];
		std::string dylibPathStr = [dylibPath UTF8String];
		
		ZMachO machO;
		bool initSuccess = machO.Init(filePathStr.c_str());
		if (!initSuccess) {
			gtimer.Print(">>> Failed to initialize ZMachO.");
			return false;
		}
		
		bool success = machO.InjectDylib(weakInject, dylibPathStr.c_str());
		
		machO.Free();
		
		if (success) {
			gtimer.Print(">>> Dylib injected successfully!");
			return true;
		} else {
			gtimer.Print(">>> Failed to inject dylib.");
			return false;
		}
	}
}

bool UninstallDylibs(NSString *filePath, NSArray<NSString *> *dylibPathsArray) {
	ZTimer gtimer;
	@autoreleasepool {
		std::string filePathStr = [filePath UTF8String];
		std::set<std::string> dylibsToRemove;
		
		for (NSString *dylibPath in dylibPathsArray) {
			dylibsToRemove.insert([dylibPath UTF8String]);
		}
		
		ZMachO machO;
		bool initSuccess = machO.Init(filePathStr.c_str());
		if (!initSuccess) {
			gtimer.Print(">>> Failed to initialize ZMachO.");
			return false;
		}
		
		machO.RemoveDylib(dylibsToRemove);
		
		machO.Free();
		
		gtimer.Print(">>> Dylibs uninstalled successfully!");
		return true;
	}
}

NSArray<NSString *> *ListDylibs(NSString *filePath) {
	ZTimer gtimer;
	@autoreleasepool {
		NSMutableArray<NSString *> *dylibPathsArray = [NSMutableArray array];
		
		std::string filePathStr = [filePath UTF8String];
		
		ZMachO machO;
		bool initSuccess = machO.Init(filePathStr.c_str());
		if (!initSuccess) {
			gtimer.Print(">>> Failed to initialize ZMachO.");
			return nil;
		}
		
		std::vector<std::string> dylibPaths = machO.ListDylibs();
		
		if (!dylibPaths.empty()) {
			gtimer.Print(">>> List of dylibs in the Mach-O file:");
			for (const std::string &dylibPath : dylibPaths) {
				NSString *dylibPathStr = [NSString stringWithUTF8String:dylibPath.c_str()];
				[dylibPathsArray addObject:dylibPathStr];
			}
		} else {
			gtimer.Print(">>> No dylibs found in the Mach-O file.");
		}
		
		machO.Free();
		
		return [dylibPathsArray copy];
	}
}

bool ChangeDylibPath(NSString *filePath, NSString *oldPath, NSString *newPath) {
	ZTimer gtimer;
	@autoreleasepool {
		std::string filePathStr = [filePath UTF8String];
		std::string oldPathStr = [oldPath UTF8String];
		std::string newPathStr = [newPath UTF8String];
		
		ZMachO machO;
		bool initSuccess = machO.Init(filePathStr.c_str());
		if (!initSuccess) {
			gtimer.Print(">>> Failed to initialize ZMachO.");
			return false;
		}
		
		bool success = machO.ChangeDylibPath(oldPathStr.c_str(), newPathStr.c_str());
		
		machO.Free();
		
		if (success) {
			gtimer.Print(">>> Dylib path changed successfully!");
			return true;
		} else {
			gtimer.Print(">>> Failed to change dylib path.");
			return false;
		}
	}
}

int BatSignEngineSeal(
	NSString *app,
	NSString *prov,
	NSString *key,
	NSString *pass,
	NSString *entitlement,
	NSString *bundleid,
	NSString *displayname,
	NSString *bundleversion,
	bool adhoc,
	bool excludeprovion,
	void(^completionHandler)(BOOL success, NSError *error)
) {
	ZTimer atimer;
	ZTimer gtimer;
	
	bool bForce = true;
	bool bWeakInject = false;
	bool bAdhoc = adhoc;
	bool bSHA256Only = false;
	
	string strCertFile;
	string strPKeyFile;
	string strProvFile;
	string strPassword;
	string strBundleId;
	string strBundleVersion;
	string strDisplayName;
	string strEntitleFile;
	vector<string> arrDylibFiles;
	vector<string> arrDisDylibFiles;
	
	strPKeyFile = [key cStringUsingEncoding:NSUTF8StringEncoding];
	strProvFile = [prov cStringUsingEncoding:NSUTF8StringEncoding];
	strPassword = [pass cStringUsingEncoding:NSUTF8StringEncoding];
	strEntitleFile = [entitlement cStringUsingEncoding:NSUTF8StringEncoding];
	
	strBundleId = [bundleid cStringUsingEncoding:NSUTF8StringEncoding];
	strDisplayName = [displayname cStringUsingEncoding:NSUTF8StringEncoding];
	strBundleVersion = [bundleversion cStringUsingEncoding:NSUTF8StringEncoding];
	
	string strPath = [app cStringUsingEncoding:NSUTF8StringEncoding];
	if (!ZFile::IsFileExists(strPath.c_str())) {
		ZLog::ErrorV(">>> Invalid path! %s\n", strPath.c_str());
		return -1;
	}
	
	ZSignAsset zsa;
	if (!zsa.Init(strCertFile, strPKeyFile, strProvFile, strEntitleFile, strPassword, bAdhoc, bSHA256Only, false)) {
		return -1;
	}
	
	bool bEnableCache = true;
	string strFolder = strPath;
	
	atimer.Reset();
	ZBundle bundle;
	bool bRet = bundle.SignFolder(&zsa, strFolder, strBundleId, strBundleVersion, strDisplayName, arrDylibFiles, bForce, bWeakInject, bEnableCache, excludeprovion);
	ZLog::PrintV(">>> Signing:\t%s %s\n", strPath.c_str(), (bAdhoc ? " (Ad-hoc)" : ""));
	atimer.PrintResult(bRet, ">>> Signed %s!", bRet ? "OK" : "Failed");
	
	NSError* signError = nil;
	if(!bundle.signFailedFiles.empty()) {
		NSDictionary* userInfo = @{
			NSLocalizedDescriptionKey : [NSString stringWithUTF8String:bundle.signFailedFiles.c_str()]
		};
		signError = [NSError errorWithDomain:@"Failed to Sign" code:-1 userInfo:userInfo];
	}
	
	completionHandler(bRet, signError);
	
	gtimer.Print(">>> Done.");
	return bRet ? 0 : -1;
}


int BatSignEngineCheckCert(
	NSString *prov,
	NSString *key,
	NSString *pass,
	void(^completionHandler)(int status, NSDate* expirationDate, NSString *error)
) {
	ZTimer gtimer;
	
	string strCertFile;
	string strPKeyFile;
	string strProvFile;
	string strPassword;
	string strEntitleFile;
		
	if (!key || !prov || !pass) {
		completionHandler(2, nil, @"One or more required paths or password is missing.");
		return -1;
	}
		
	strPKeyFile = [key cStringUsingEncoding:NSUTF8StringEncoding];
	strProvFile = [prov cStringUsingEncoding:NSUTF8StringEncoding];
	strPassword = [pass cStringUsingEncoding:NSUTF8StringEncoding];

	__block ZSignAsset zsa;
		
	if (!zsa.Init(strCertFile, strPKeyFile, strProvFile, strEntitleFile, strPassword, false, false, false)) {
		completionHandler(2, nil, @"Unable to initialize certificate. Please check your password.");
		return -1;
	}
		
	X509* cert = (X509*)zsa.m_x509Cert;
	if (!cert) {
		completionHandler(2, nil, @"Unable to load the certificate identity.");
		return -1;
	}
	BIO *brother1 = NULL;
	unsigned long issuerHash = X509_issuer_name_hash((X509*)cert);
	if (0x817d2f7a == issuerHash) {
		brother1 = BIO_new_mem_buf(ZSignAsset::s_szAppleDevCACert, (int)strlen(ZSignAsset::s_szAppleDevCACert));
	} else if (0x9b16b75c == issuerHash) {
		brother1 = BIO_new_mem_buf(ZSignAsset::s_szAppleDevCACertG3, (int)strlen(ZSignAsset::s_szAppleDevCACertG3));
	} else {
		completionHandler(2, nil, @"Unable to determine issuer of the certificate. It is signed by Apple Developer?");
		return -2;
	}
		
	if (!brother1)
	{
		completionHandler(2, nil, @"Unable to initialize issuer certificate.");
		return -3;
	}
		
	X509 *issuer = PEM_read_bio_X509(brother1, NULL, 0, NULL);
	
	if (!issuer) {
		BIO_free(brother1);
		completionHandler(2, nil, @"Error loading cert or issuer");
		return -4;
	}
	
	// Extract OCSP URL from cert
	STACK_OF(ACCESS_DESCRIPTION)* aia = (STACK_OF(ACCESS_DESCRIPTION)*)X509_get_ext_d2i((X509*)cert, NID_info_access, 0, 0);
	if (!aia) {
		X509_free(issuer);
		BIO_free(brother1);
		completionHandler(2, nil, @"No AIA (OCSP) extension found in certificate");
		return -5;
	}
	
	ASN1_IA5STRING* uri = nullptr;
	for (int i = 0; i < sk_ACCESS_DESCRIPTION_num(aia); i++) {
		ACCESS_DESCRIPTION* ad = sk_ACCESS_DESCRIPTION_value(aia, i);
		if (OBJ_obj2nid(ad->method) == NID_ad_OCSP &&
			ad->location->type == GEN_URI) {
			uri = ad->location->d.uniformResourceIdentifier;
			
			break;
		}
	}
	
	if (!uri) {
		sk_ACCESS_DESCRIPTION_pop_free(aia, ACCESS_DESCRIPTION_free);
		X509_free(issuer);
		BIO_free(brother1);
		completionHandler(2, nil, @"No OCSP URI found in certificate.");
		return -6;
	}
	
	OCSP_REQUEST* req = OCSP_REQUEST_new();
	if (!req) {
		sk_ACCESS_DESCRIPTION_pop_free(aia, ACCESS_DESCRIPTION_free);
		X509_free(issuer);
		BIO_free(brother1);
		completionHandler(2, nil, @"Could not allocate certificate revocation request.");
		return -7;
	}
	OCSP_CERTID* requestCertID = OCSP_cert_to_id(nullptr, cert, issuer);
	OCSP_CERTID* cert_id = OCSP_cert_to_id(nullptr, cert, issuer);
	if (!requestCertID || !cert_id || !OCSP_request_add0_id(req, requestCertID)) {
		if (requestCertID) OCSP_CERTID_free(requestCertID);
		if (cert_id) OCSP_CERTID_free(cert_id);
		OCSP_REQUEST_free(req);
		sk_ACCESS_DESCRIPTION_pop_free(aia, ACCESS_DESCRIPTION_free);
		X509_free(issuer);
		BIO_free(brother1);
		completionHandler(2, nil, @"Could not construct certificate revocation request.");
		return -7;
	}
	requestCertID = NULL; // owned by req and released with it

	// Everything the reply block touches has to be the block's own.
	//
	// The certificate it used to be handed belongs to the asset this function
	// borrowed it from, and the id it was handed was owned by a request that has
	// been freed by the time the reply arrives. OpenSSL then parsed memory that
	// was no longer anybody's, which is a segfault a few seconds after a
	// certificate is imported or checked — and from the outside it looks like
	// the app simply vanished in the middle of a job.
	X509* responseCert = X509_dup(cert);
	unsigned char* der = 0;
	const int len = i2d_OCSP_REQUEST(req, &der);
	if (!responseCert || len <= 0 || !der) {
		if (responseCert) X509_free(responseCert);
		OPENSSL_free(der);
		OCSP_CERTID_free(cert_id);
		OCSP_REQUEST_free(req);
		sk_ACCESS_DESCRIPTION_pop_free(aia, ACCESS_DESCRIPTION_free);
		X509_free(issuer);
		BIO_free(brother1);
		completionHandler(2, nil, @"Could not serialize certificate revocation request.");
		return -8;
	}
	
	// The URL is taken out of the ASN1 string by its own length. An IA5String is
	// not a C string and is not terminated like one: reading it as one walks off
	// the end of the certificate into whatever follows it in memory, and the
	// request goes to a URL made of somebody else's bytes.
	NSString *uriText = (uri->data && uri->length > 0 && uri->length < 512)
		? [[NSString alloc] initWithBytes:uri->data
								   length:(NSUInteger)uri->length
								 encoding:NSASCIIStringEncoding]
		: nil;
	NSURL *ocspURL = uriText ? [NSURL URLWithString:uriText] : nil;
	NSMutableURLRequest *request = ocspURL ? [NSMutableURLRequest requestWithURL:ocspURL] : nil;

	if (!request) {
		OPENSSL_free(der);
		sk_ACCESS_DESCRIPTION_pop_free(aia, ACCESS_DESCRIPTION_free);
		OCSP_REQUEST_free(req);
		X509_free(issuer);
		BIO_free(brother1);
		if (responseCert) {
			X509_free(responseCert);
		}
		OCSP_CERTID_free(cert_id);
		completionHandler(2, nil, @"The certificate does not carry a usable OCSP URL.");
		return -6;
	}

	[request setHTTPMethod:@"POST"];
	[request setHTTPBody:[NSData dataWithBytes:der length:len]];
	[request setValue:@"application/ocsp-request" forHTTPHeaderField:@"Content-Type"];
	[request setValue:@"application/ocsp-response" forHTTPHeaderField:@"Accept"];
	
	OPENSSL_free(der);
	if (aia) {
		sk_ACCESS_DESCRIPTION_pop_free(aia, ACCESS_DESCRIPTION_free);
	}
	OCSP_REQUEST_free(req);
	X509_free(issuer);
	BIO_free(brother1);
	
	NSURLSession *session = [NSURLSession sharedSession];
	NSURLSessionDataTask *task = [session dataTaskWithRequest:request
											completionHandler:^(NSData * _Nullable data,
																NSURLResponse * _Nullable response,
																NSError * _Nullable error) {
		if (error) {
			completionHandler(2, nil, error.localizedDescription);
			if (responseCert) {
				X509_free(responseCert);
			}
			OCSP_CERTID_free(cert_id);
			return;
		}
		
		NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
		if ([response isKindOfClass:[NSHTTPURLResponse class]] && httpResponse.statusCode == 200 && data && data.length > 0 && data.length <= 1024 * 1024) {
			// Treat the OCSP response as untrusted network input. In particular,
			// never let a decoder failure flow into OCSP_response_get1_basic():
			// URLSession may hand us a proxy page or a truncated response.
			// A reply that is not an OCSP response at all — a captive portal's
			// page, a proxy's error document, a truncated body — used to be
			// parsed as one anyway: the result of the parse was never looked at,
			// so OpenSSL carried straight on with whatever the uninitialised
			// pointer happened to hold. That is the same crash by another road.
			OCSP_RESPONSE *resp = NULL;
			const unsigned char *respBytes = (const unsigned char *)[data bytes];
			const unsigned char *respEnd = respBytes + data.length;
			if (!d2i_OCSP_RESPONSE(&resp, &respBytes, (long)data.length) || resp == NULL || respBytes != respEnd) {
				if (resp) {
					OCSP_RESPONSE_free(resp);
				}
				completionHandler(2, nil, @"Unreadable revocation response");
				if (responseCert) {
					X509_free(responseCert);
				}
				OCSP_CERTID_free(cert_id);
				return;
			}
			// A DER-valid OCSP envelope may still report that the responder
			// could not process the request. Only a successful top-level status
			// carries the BasicOCSPResponse used below; reject other statuses
			// before asking OpenSSL to extract one.
			if (OCSP_response_status(resp) != OCSP_RESPONSE_STATUS_SUCCESSFUL) {
				completionHandler(2, nil, @"Revocation responder returned a non-success status");
				OCSP_RESPONSE_free(resp);
				if (responseCert) {
					X509_free(responseCert);
				}
				OCSP_CERTID_free(cert_id);
				return;
			}
			OCSP_BASICRESP *basic = OCSP_response_get1_basic(resp);
			if (!basic) {
				completionHandler(2, nil, @"Revocation response contains no valid status data");
				OCSP_RESPONSE_free(resp);
				if (responseCert) {
					X509_free(responseCert);
				}
				OCSP_CERTID_free(cert_id);
				return;
			}
			ASN1_TIME *expirationDateAsn1 = responseCert ? X509_get_notAfter(responseCert) : NULL;
			// The ASN1 time is not a C string either; it is copied by its own
			// length rather than read until a NUL that may not be there.
			NSString *dateBody = (expirationDateAsn1 && expirationDateAsn1->data)
				? [[NSString alloc] initWithBytes:expirationDateAsn1->data
										   length:(NSUInteger)expirationDateAsn1->length
										 encoding:NSASCIIStringEncoding]
				: nil;
			NSString *fullDateString = dateBody ? [@"20" stringByAppendingString:dateBody] : nil;
			
			NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
			formatter.dateFormat = @"yyyyMMddHHmmss'Z'";
			formatter.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
			formatter.locale = NSLocale.currentLocale;
			NSDate *expirationDate = [formatter dateFromString:fullDateString];
			
			int status = 2, reason = 0;
			if (OCSP_resp_find_status(basic, cert_id, &status, &reason, NULL, NULL, NULL)) {
				completionHandler(status, expirationDate, nil);
			} else {
				completionHandler(2, expirationDate, nil);
			}
			
			OCSP_CERTID_free(cert_id);
			OCSP_BASICRESP_free(basic);
			OCSP_RESPONSE_free(resp);
			if (responseCert) {
				X509_free(responseCert);
			}
			
			
		} else {
			completionHandler(2, nil, @"Invalid response or no data");
			if (responseCert) X509_free(responseCert);
			OCSP_CERTID_free(cert_id);
			return;
		}
	}];
	
	[task resume];
	return 1;
}



}
