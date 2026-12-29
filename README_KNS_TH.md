# 5013-KNS

Fork จาก [samiffx/project](https://github.com/samiffx/project) + ระบบ **KNS** (แบบ [3105-kns](https://github.com/champfrungfring-collab/3105-kns)) สำหรับ client **`5013`**

- Login / คีย์ผ่าน KNS_Web (`/getudid.php?app=5013`, `/api/activate`)
- ดึงแพตช์ออนไลน์: ตั้งค่า → **KNS · คีย์และแพตช์** → ไฟล์อยู่ที่ **ไฟล์ → ฉัน → KNS-Patch**
- แพตช์ RoV ใช้ flow ปกติของ 5013

## Build IPA บน GitHub

1. Push ขึ้น `champfrungfring-collab/5013-kns`
2. Actions → **Build 5013-KNS IPA** (รันอัตโนมัติเมื่อ push `main`)
3. ดาวน์โหลด artifact **5013-KNS-IPA**  
   หรือ push tag `v*` เพื่อสร้าง Release พร้อมไฟล์ `.ipa`

## โฮสต์ KNS

แก้ URL ใน `ThreeOneOSSix/helpers/KNSConfig.swift` แล้ว commit ก่อน build  
คู่มือเว็บ: `KNS_Web/README_5013_TH.txt`

## เทียบกับ quangbaong/app5013

[Release สาธารณะ](https://github.com/quangbaong/app5013) ไม่มี gate KNS — ต้องใช้ IPA จาก repo นี้เท่านั้น