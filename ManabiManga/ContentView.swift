//
//  ContentView.swift
//  ManabiManga
//
//  Created by Angan Samadder on 10/22/25.
//

import SwiftUI

struct ContentView: View {
    var body: some View {
        DocumentLibraryView()
    }
}

#Preview {
    ContentView()
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
}
