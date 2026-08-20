Id runningUserId = UserInfo.getUserId();
Id requestId = OffboardingService.startScan(runningUserId);
System.debug('E2E_REQUEST_ID: ' + requestId);
