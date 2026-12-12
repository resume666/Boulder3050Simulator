//
//  SceneDelegate.swift
//  Boulder3050Simulator
//
//  Created by 施昶澤 on 2026/12/7.
//

import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    // MARK: - Scene 連線

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        configureWindow(in: scene as? UIWindowScene)
    }

    // MARK: - 主視窗初始化與型別保護

    func configureWindow(in windowScene: UIWindowScene?) {

        guard let windowScene = windowScene else {
            return
        }

        let window = UIWindow(windowScene: windowScene)

        window.rootViewController = ViewController()

        self.window = window

        window.makeKeyAndVisible()
    }

    // MARK: - Scene 中斷與資源釋放

    func sceneDidDisconnect(_ scene: UIScene) {

        let controller =
            window?.rootViewController as? ViewController

        controller?.sceneDisconnected()

        window = nil
    }

    // MARK: - App 使用狀態

    func sceneDidBecomeActive(_ scene: UIScene) {
        print("[Scene] ACTIVE")
    }

    func sceneWillResignActive(_ scene: UIScene) {
        print("[Scene] INACTIVE")
    }

    // MARK: - App 前景與背景

    func sceneWillEnterForeground(_ scene: UIScene) {
        print("[Scene] FOREGROUND")
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        print("[Scene] BACKGROUND")
    }
}
