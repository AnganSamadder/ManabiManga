//
//  ManabiMangaApp.swift
//  ManabiManga
//
//  Created by Angan Samadder on 10/22/25.
//

import SwiftUI

@main
struct ManabiMangaApp: App {
    let persistenceController = PersistenceController.shared
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
        }
    }
}
