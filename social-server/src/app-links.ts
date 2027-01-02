// 초대 링크를 브라우저 없이 여는 앱. 휴대폰이 이 주소에서 직접 읽어 앱의 서명과 맞춰 본다.
// 비밀값이 아니다. 서명을 바꾸면 docs/ANDROID_SIGNING.md와 함께 고친다.
export const appleAppLinks = {
  applinks: { details: [{ appIDs: ['A6Y73X2ZLS.com.littlebit0.daily'], components: [{ '/': '/invite' }] }] },
};

export const androidAppLinks = [
  {
    relation: ['delegate_permission/common.handle_all_urls'],
    target: {
      namespace: 'android_app',
      package_name: 'com.littlebit0.dailycalendar',
      sha256_cert_fingerprints: [
        // Google Play 앱 서명. 뒤의 둘은 Play가 함께 쓰는 하이브리드 서명이다.
        '32:5C:46:4D:62:AA:C5:56:40:E4:37:CC:AE:4B:5A:BC:0B:C8:24:D8:DF:02:72:C6:1B:C2:E4:11:A9:D4:F6:86',
        '70:C5:8E:5B:26:A2:CF:A2:D8:8A:AF:13:71:C0:6B:93:ED:00:53:79:71:8C:CE:F3:15:9B:D8:00:34:1D:9F:BA',
        '52:7F:AA:67:BF:B4:FB:68:02:FE:16:DB:CD:7B:52:97:D5:30:DB:3C:4E:14:78:0C:47:BB:80:88:80:51:F4:A6',
        // GitHub에 올리는 APK
        '42:4C:0B:B7:EE:CC:BB:1D:A6:B2:D3:3E:1E:74:85:96:AF:6E:8D:0F:41:98:30:F9:C3:66:D1:0D:FA:94:70:29',
      ],
    },
  },
];
