import Foundation
import Testing
import VersaillesCore
import VersaillesTestSupport
@testable import VersaillesRuntime

/// "Abre o Notas e escreve comprar pão": the note is made and written with no model, and nothing goes into the one the application opens on.
@Suite("Opening an application to write some words")
struct OpenThenWriteLoopTests {
    private static func room(front: String, isOpen: Bool = true, plans: [String] = []) -> ItemRoom {
        var notes = ItemMac.notes
        // Opened, it is on its last note, with the cursor in it.
        (notes.isOpen, notes.cursor) = (isOpen, 0)
        let apps = [ItemMac.browser, ItemMac.terminal, notes]
        return ItemRoom(ItemMac(front: front, apps), installed: apps, plans: plans, probes: true)
    }

    @Test("In a new note", arguments: ["Ardia", "Terminal"], [
        ("abre o Notas e escreve comprar pão", "comprar pão"), ("Abre as Notas e digita bom dia.", "bom dia"), ("open Notas and write call John tomorrow", "call John tomorrow"),
    ])
    func whole(front: String, asked: (words: String, note: String)) async {
        for isOpen in [true, false] {
            let room = Self.room(front: front, isOpen: isOpen)
            await room.say(asked.words, locale: asked.words.hasPrefix("open") ? "en-US" : "pt-BR")
            #expect(room.mac.pages("Notas") == [ItemMac.oldNote, asked.note], "\(room.mac.done) \(room.lines)")
            #expect(room.plansAsked == 0 && room.textsAsked == 0, "\(room.lines)")
        }
    }

    @Test("The same when the application opens while they are still speaking", arguments: [
        (["abre o Notas", "e escreve comprar pão"], "comprar pão"), (["abre as Notas", "e digita bom dia"], "bom dia"), (["abre as Notas", "e anota comprar leite"], "comprar leite"),
    ])
    func pieces(_ pieces: [String], note: String) async {
        for isOpen in [true, false] {
            let room = Self.room(front: "Ardia", isOpen: isOpen)
            await room.hold(pieces)
            #expect(room.mac.pages("Notas") == [ItemMac.oldNote, note], "\(room.mac.done) \(room.lines)")
            #expect(room.plansAsked == 0 && room.textsAsked == 0, "\(room.lines)")
        }
    }

    @Test("A text to be made is still written by the text model", arguments: [["abre as Notas e escreve um poema sobre o mar"], ["abre as Notas", "e escreve um poema sobre o mar"]])
    func composed(_ pieces: [String]) async {
        let room = Self.room(front: "Ardia")
        await room.hold(pieces)
        #expect(room.mac.pages("Notas").count == 2 && room.mac.pages("Notas").first == ItemMac.oldNote && room.textsAsked == 1, "\(room.mac.done) \(room.lines)")
    }

    @Test("A password said aloud is not written", arguments: [["abre o Notas e escreve minha senha é girassol42"], ["abre o Notas", "e escreve minha senha é girassol42"]])
    func withheld(_ pieces: [String]) async {
        let room = Self.room(front: "Ardia", plans: ["done", "done"])
        await room.hold(pieces)
        #expect(room.mac.allTyped.isEmpty, "\(room.mac.done) \(room.lines)")
    }
}
