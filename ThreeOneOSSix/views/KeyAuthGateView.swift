import SwiftUI
import UIKit

struct KeyAuthGateView: View {
    @ObservedObject var keyAuth: KeyAuthManager
    @State private var copiedToast = false

    private var keyExpired: Bool {
        keyAuth.statusText.contains("หมดอายุ") || keyAuth.statusText.contains("สิทธิ์หมด")
    }

    private var deviceFull: Bool {
        keyAuth.statusText.contains("ครบจำนวนเครื่อง") || keyAuth.statusText.contains("เครื่องเต็ม")
    }

    private var alertActive: Bool { keyExpired || deviceFull }

    private var brandImage: UIImage? {
        if let path = Bundle.main.path(forResource: "menu_icon", ofType: "jpg"),
           let img = UIImage(contentsOfFile: path) {
            return img
        }
        return UIImage(named: "menu_icon")
    }

    var body: some View {
        ZStack {
            Color(red: 0.027, green: 0.043, blue: 0.035)
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    Color(red: 0.067, green: 0.910, blue: 0.486).opacity(0.18),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.22),
                startRadius: 10,
                endRadius: 340
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                Spacer()

                VStack(spacing: 16) {
                    Group {
                        if let brandImage {
                            Image(uiImage: brandImage)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(Color(red: 0.067, green: 0.910, blue: 0.486))
                        }
                    }
                    .frame(width: 78, height: 78)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(Color(red: 0.110, green: 0.341, blue: 0.227), lineWidth: 1.5)
                    )

                    VStack(spacing: 6) {
                        Text(keyAuth.hasRealUDID ? "ใส่คีย์เพื่อใช้งาน" : (keyAuth.needsProfileInstall ? "ติดตั้งโปรไฟล์ UDID อีกครั้ง" : "รับ UDID ก่อนใส่คีย์"))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color(red: 0.949, green: 0.969, blue: 0.957))

                        Text("KOENIGSEGG-KNS • 5013")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(red: 0.067, green: 0.910, blue: 0.486))
                    }

                    Text(keyAuth.statusText)
                        .font(alertActive ? .subheadline.weight(.bold) : .footnote)
                        .foregroundStyle(alertActive ? Color.white : Color(red: 0.545, green: 0.635, blue: 0.588))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, alertActive ? 12 : 8)
                        .padding(.vertical, alertActive ? 10 : 0)
                        .frame(maxWidth: .infinity)
                        .background(alertActive ? (keyExpired ? Color(red: 0.86, green: 0.12, blue: 0.18) : Color(red: 0.95, green: 0.55, blue: 0.05)) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if keyAuth.isLoading {
                        ProgressView()
                            .tint(Color(red: 0.067, green: 0.910, blue: 0.486))
                            .scaleEffect(1.1)
                            .padding(.vertical, 2)
                    }

                    if !keyAuth.deviceUDID.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "iphone.gen3")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(red: 0.067, green: 0.910, blue: 0.486))
                            Text(keyAuth.deviceUDID)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(Color(red: 0.949, green: 0.969, blue: 0.957))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button {
                                keyAuth.copyUDID()
                                copiedToast = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                                    copiedToast = false
                                }
                            } label: {
                                Text(copiedToast ? "คัดลอกแล้ว" : "คัดลอก UDID")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Color(red: 0.027, green: 0.043, blue: 0.035))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color(red: 0.067, green: 0.910, blue: 0.486))
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color(red: 0.043, green: 0.071, blue: 0.059))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color(red: 0.114, green: 0.176, blue: 0.145), lineWidth: 1)
                        )
                    }

                    if keyAuth.hasRealUDID {
                    TextField("ใส่คีย์", text: $keyAuth.keyInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .background(Color(red: 0.043, green: 0.071, blue: 0.059))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Button {
                        if keyAuth.hasRealUDID {
                            keyAuth.retryVerification()
                        } else if keyAuth.needsProfileInstall {
                            keyAuth.openProfileLink()
                        } else {
                            keyAuth.openUDIDLink()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: keyAuth.hasRealUDID ? "key.fill" : "link")
                                .font(.subheadline.weight(.bold))
                            Text(keyAuth.hasRealUDID ? "เปิดใช้คีย์" : (keyAuth.needsProfileInstall ? "ติดตั้งโปรไฟล์ UDID" : "เปิดลิงก์รับ UDID"))
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(Color(red: 0.027, green: 0.043, blue: 0.035))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.118, green: 0.949, blue: 0.514),
                                    Color(red: 0.067, green: 0.910, blue: 0.486)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(.top, 4)
                }
                .padding(22)
                .background(Color(red: 0.055, green: 0.086, blue: 0.071))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(
                            alertActive
                                ? (keyExpired ? Color(red: 1.0, green: 0.28, blue: 0.32) : Color(red: 1.0, green: 0.72, blue: 0.16))
                                : Color(red: 0.114, green: 0.176, blue: 0.145),
                            lineWidth: alertActive ? 2 : 1
                        )
                )
                .padding(.horizontal, 20)
                .frame(maxWidth: 460)

                if keyAuth.needsProfileInstall || (!keyAuth.hasRealUDID && !keyAuth.deviceUDID.isEmpty) {
                    Button {
                        keyAuth.openVPNDeviceManagement()
                    } label: {
                        Text("เปิด การจัดการ VPN และอุปกรณ์")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(red: 0.545, green: 0.635, blue: 0.588))
                    }
                    .padding(.bottom, 4)
                }

                Spacer()

                Text("https://t.me/koenigseggadmin")
                    .font(.caption2)
                    .foregroundStyle(Color(red: 0.545, green: 0.635, blue: 0.588).opacity(0.8))
                    .padding(.bottom, 16)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            keyAuth.startVerificationIfNeeded()
        }
    }
}
